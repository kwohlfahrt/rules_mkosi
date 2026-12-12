#!/usr/bin/bash

set -euo pipefail

join_by() { local IFS="$1"; shift; echo "$*"; }

MANIFESTS=()
REPOS=()
ARCHITECTURES=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --arch) ARCHITECTURES+=("$2"); shift;;
        --config) CONFIG="$2"; shift;;
        --repos) REPOS+=("$2"); shift;;
        --metadata) METADATA="$2"; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) MANIFESTS+=("$1");;
    esac
    shift
done

ARCHS=$(join_by , "${ARCHITECTURES[@]}")

yq ea -o json '. as $doc ireduce ({}; . *+ $doc)' "${MANIFESTS[@]}" > "$OUT"
yq -i -p json --prettyPrint -o json '
    .data.repositories |= unique_by(.id)
    | .data.packages.noarch |= (
        ( . // [])
        | group_by(.checksum)
        # All entries are identical, except for parent architectures
        | map(.[0] * {"parent_archs": [.[].parent_archs[]] | sort})
        | sort_by(.name, .evr)
    )
' "$OUT"

meta=$(mktemp)
confhash=$(sha256sum -b "$CONFIG" | cut -d' ' -f1)
repohashes=$(mktemp)
find "${REPOS[@]}" -type f -name "*.repo" | xargs sha256sum -b | cut -d' ' -f1 > "$repohashes"
confhash=$confhash repohashes=$repohashes archs="$ARCHS" yq '. + {
    "conf": strenv(confhash),
    "arch": strenv(archs) | split(","),
    "repos": (load_str(strenv(repohashes)) | split("\n") | filter(. != ""))
}' < "$METADATA" > "$meta"
meta=$meta yq -i --prettyPrint -o json '.inputs = load(strenv(meta)) | sort_keys(..)' "$OUT"
