#!/usr/bin/bash

set -eu

join_by() { local IFS="$1"; shift; echo "$*"; }

PKGS=()
REPOS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --config) CONFIG="$2"; shift;;
        --repos) REPOS+=("$2"); shift;;
        --baseroot) BASEROOT="$2"; shift;;
        --metadata) METADATA="$2"; shift;;
        --signing-keys) SIGNING_KEYS="$2"; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) PKGS+=("$1");;
    esac
    shift
done

manifest=$(mktemp)
root=$(mktemp -d)

if [[ -v BASEROOT ]]; then
    tar -xf "$BASEROOT" -C "$root"
fi

REPOSDIR="$(join_by , "${REPOS[@]}")"

dnf manifest new --installroot="$root" --use-system --manifest="$manifest" \
    --config="$CONFIG" --setopt=reposdir="$REPOSDIR" "${PKGS[@]}"


# The manifest format supports an srpm field, but `dnf manifest new` does
# not emit it; resolve it here so fetches can fall back to Koji, which
# keeps packages that have been garbage-collected from the mirrors.
readarray -t nevras < <(
    yq '.data.packages | to_entries[] | .key as $arch | .value[] | .name + "-" + .evr + "." + $arch' < "$manifest"
)
srpms=$(mktemp)
dnf repoquery --installroot="$root" --config="${CONFIG}" --setopt=reposdir="$REPOSDIR" \
    --queryformat '"%{name}": "%{sourcerpm}"\n' "${nevras[@]}" > "$srpms"
srpms=$srpms yq -i 'load(strenv(srpms)) as $srpms | .data.packages[][] |= (
    .name as $n | .srpm = ($srpms.[$n] | sub("\\.rpm$", ""))
)' "$manifest"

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

if [[ -v SIGNING_KEYS ]]; then
    # Record each repository's signing key, so fetches can locate the signed
    # copies on Koji.
    keys=$SIGNING_KEYS yq -i 'load(strenv(keys)) as $keys | .data.repositories |= map(
        .id as $id | with(select($keys | has($id)); .signing_key = $keys[$id])
    )' "$manifest"
fi

meta=$(mktemp)
confhash=$(sha256sum -b "$CONFIG" | cut -d' ' -f1)
repohashes=$(mktemp)
find "${REPOS[@]}" -type f -name "*.repo" | xargs sha256sum -b | cut -d' ' -f1 > "$repohashes"
confhash=$confhash repohashes=$repohashes yq '. + {
    "conf": strenv(confhash),
    "repos": (load_str(strenv(repohashes)) | split("\n") | filter(. != ""))
}' < "$METADATA" > "$meta"
meta=$meta yq --prettyPrint -o json '.inputs = load(strenv(meta)) | sort_keys(..)' < "$manifest" > "$OUT"
