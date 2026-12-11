#!/usr/bin/bash

set -euo pipefail

join_by() { local IFS="$1"; shift; echo "$*"; }

PKGS=()
REPOS=()
ARCHITECTURES=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --config) CONFIG="$2"; shift;;
        --repos) REPOS+=("$2"); shift;;
        --arch) ARCHITECTURES+=("$2"); shift;;
        --baseroot) BASEROOT="$2"; shift;;
        --metadata) METADATA="$2"; shift;;
        --koji-urls) KOJI_URLS="$2"; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) PKGS+=("$1");;
    esac
    shift
done

manifest=$(mktemp)
repoinfo=$(mktemp)
root=$(mktemp -d)

if [[ -v BASEROOT ]]; then
    tar -xf "$BASEROOT" -C "$root"
fi

REPOSDIR="$(join_by , "${REPOS[@]}")"
ARCHS="$(join_by , "${ARCHITECTURES[@]}")"

dnf manifest new --arch="$ARCHS" --installroot="$root" --use-system \
    --manifest="$manifest" --config="$CONFIG" --setopt=reposdir="$REPOSDIR" \
    "${PKGS[@]}"

dnf repo info --json --installroot="$root" --config="$CONFIG" \
    --setopt=reposdir="$REPOSDIR" > "$repoinfo"

# The manifest format supports an srpm field, but `dnf manifest new` does
# not emit it; resolve it here so fetches can fall back to Koji, which
# keeps packages that have been garbage-collected from the mirrors.
readarray -t nevras < <(
    yq '.data.packages | to_entries[] | .key as $arch | .value[] | .name + "-" + .evr + "." + $arch' < "$manifest"
)
if [[ "${#nevras[@]}" -lt 1 ]]; then
    echo "No packages resolved." >&2; exit 1
fi

srpms=$(mktemp)
for arch in "${ARCHITECTURES[@]}"; do
    dnf repoquery --installroot="$root" --forcearch="$arch" \
        --config="$CONFIG" --setopt=reposdir="$REPOSDIR" \
        --queryformat '"%{name}-%{evr}.%{arch}": "%{sourcerpm}"\n' \
        "${nevras[@]}"
done | sort -u > "$srpms"

# The architecture is the key above each package, not a field on it
srpms=$srpms yq -i '
    load(strenv(srpms)) as $srpms
    | .data.packages |= with_entries(.key as $arch
        | .value[] |= ((.name + "-" + .evr + "." + $arch) as $nevra
            | .srpm = ($srpms[$nevra] | sub("\\.rpm$", ""))
        )
    )
' "$manifest"

if [[ -v BASEROOT ]]; then
    readarray -t overlap < <(
        comm -12 \
            <(rpm -qa --root "$root" --qf '%{NAME}\n' | sort -u) \
            <(yq '.data.packages[][].name' < "$manifest" | sort -u)
    )

    if [[ "${#overlap[@]}" -gt 0 ]]; then
        echo "ERROR: would overwrite packages in baseroot:" "${overlap[@]}" >&2
        exit 1
    fi
fi

# Record each repository's package signing keys: where to fetch them, a
# checksum to pin them, and their fingerprints (Koji files signed copies under
# the key ID).
#
# dnf escapes "/" in its JSON, which yq's YAML parser rejects, so parse it as
# JSON. Going via a file makes a yq failure fatal.
keylist=$(mktemp)
yq -p json -o tsv '.[] | .id as $id | .gpg_key[] | [$id, .]' < "$repoinfo" > "$keylist"
while IFS=$'\t' read -r repo_id url; do
    keyfile=$(mktemp)
    curl --fail --silent --show-error --location --output "$keyfile" "$url"

    # A scratch keyring per file, so the fingerprints listed are this file's
    keydb=$(mktemp -d)
    rpmkeys --dbpath "$keydb" --import "$keyfile"
    fingerprints=$(rpmkeys --dbpath "$keydb" --list | cut -d' ' -f1 | sort)
    sha256=$(sha256sum -b "$keyfile" | cut -d' ' -f1)

    # Repositories that contributed no packages are not in the manifest, so
    # this matches nothing for them.
    repo_id=$repo_id url=$url sha256=$sha256 fingerprints=$fingerprints \
        yq -i '(.data.repositories[] | select(.id == strenv(repo_id)) | .gpgkeys) += [{
            "url": strenv(url),
            "sha256": strenv(sha256),
            "fingerprints": (strenv(fingerprints) | split("\n"))
        }]' "$manifest"
done < "$keylist"

if [[ -v KOJI_URLS ]]; then
    # Record which repositories are archived on a Koji instance, so fetches can
    # fall back to it.
    koji=$KOJI_URLS yq -i 'load(strenv(koji)) as $koji | .data.repositories |= map(
        .id as $id | with(select($koji | has($id)); .koji_url = $koji[$id])
    )' "$manifest"
fi

meta=$(mktemp)
confhash=$(sha256sum -b "$CONFIG" | cut -d' ' -f1)
repohashes=$(mktemp)
find "${REPOS[@]}" -type f -name "*.repo" | xargs sha256sum -b | cut -d' ' -f1 > "$repohashes"
confhash=$confhash repohashes=$repohashes arch="$ARCHS" yq '. + {
    "conf": strenv(confhash),
    "arch": strenv(arch) | split(","),
    "repos": (load_str(strenv(repohashes)) | split("\n") | filter(. != ""))
}' < "$METADATA" > "$meta"
meta=$meta yq --prettyPrint -o json '.inputs = load(strenv(meta)) | sort_keys(..)' < "$manifest" > "$OUT"
