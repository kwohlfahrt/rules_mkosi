#!/usr/bin/bash

set -euo pipefail

join_by() { local IFS="$1"; shift; echo "$*"; }

PKGS=()
REPOS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --config) CONFIG="$2"; shift;;
        --repos) REPOS+=("$2"); shift;;
        --arch) ARCH="$2"; shift;;
        --baseroot) BASEROOT="$2"; shift;;
        --koji-urls) KOJI_URLS="$2"; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) PKGS+=("$1");;
    esac
    shift
done

repoinfo=$(mktemp)
root=$(mktemp -d)

if [[ -v BASEROOT ]]; then
    tar -xf "$BASEROOT" -C "$root"
fi

REPOSDIR="$(join_by , "${REPOS[@]}")"

# The tools tree ships the CA store, but not the bundle that curl reads. This is
# the only action that requires network, so build it inline here.
mkdir -p /etc/pki/ca-trust/extracted/pem
trust extract --format=pem-bundle --filter=ca-anchors --purpose server-auth \
    /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem

dnf manifest new --arch="$ARCH" --installroot="$root" --setopt=persistdir="$root"/var/lib/dnf \
    --use-system --manifest="$OUT" --config="$CONFIG" --setopt=reposdir="$REPOSDIR" \
    "${PKGS[@]}"
dnf repo info --json --installroot="$root" --setopt=persistdir="$root"/var/lib/dnf \
    --config="$CONFIG" --setopt=reposdir="$REPOSDIR" > "$repoinfo"

# The manifest format supports an srpm field, but `dnf manifest new` does
# not emit it; resolve it here so fetches can fall back to Koji, which
# keeps packages that have been garbage-collected from the mirrors.
readarray -t nevras < <(
    yq '.data.packages | to_entries[] | .key as $arch | .value[] | .name + "-" + .evr + "." + $arch' < "$OUT"
)
if [[ "${#nevras[@]}" -lt 1 ]]; then
    echo "No packages resolved." >&2; exit 1
fi
srpms=$(mktemp)
dnf repoquery --installroot="$root" --setopt=persistdir="$root"/var/lib/dnf \
    --forcearch="$ARCH" --config="${CONFIG}" --setopt=reposdir="$REPOSDIR" \
    --queryformat '"%{name}": "%{sourcerpm}"\n' "${nevras[@]}" > "$srpms"
srpms=$srpms yq -i 'load(strenv(srpms)) as $srpms | .data.packages[][] |= (
    .name as $n | .srpm = ($srpms.[$n] | sub("\\.rpm$", ""))
)' "$OUT"

if [[ -v BASEROOT ]]; then
    readarray -t overlap < <(
        comm -12 \
            <(rpm -qa --root "$root" --qf '%{NAME}\n' | sort -u) \
            <(yq '.data.packages[][].name' < "$OUT" | sort -u)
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
        }]' "$OUT"
done < "$keylist"

if [[ -v KOJI_URLS ]]; then
    # Record which repositories are archived on a Koji instance, so fetches can
    # fall back to it.
    koji=$KOJI_URLS yq -i 'load(strenv(koji)) as $koji | .data.repositories |= map(
        .id as $id | with(select($koji | has($id)); .koji_url = $koji[$id])
    )' "$OUT"
fi

arch=$ARCH yq -i '.data.packages.noarch[] |= (.parent_archs = [strenv(arch)])' "$OUT"
