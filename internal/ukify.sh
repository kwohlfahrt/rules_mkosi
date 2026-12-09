#!/usr/bin/bash

set -eu
shopt -s nullglob

CMDLINE=()
INITRDS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --version) VERSION="$(cat "$2")"; shift;;
        --os-release) OS_RELEASE="$2"; shift;;
        --hashes) HASHES="$2"; shift;;
        --stub) STUB="$2"; shift;;
        --linux) LINUX="$2"; shift;;
        --initrd) INITRDS+=("$2"); shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) CMDLINE+=("$1");;
    esac
    shift
done

usrhash=$(yq '.[] | select(.type == "usr-arm64" and .roothash != null).roothash' < "$HASHES")
# Images without a verity-protected /usr have no hash to pin
if [[ -n $usrhash ]]; then
    CMDLINE+=("usrhash=$usrhash")
fi

ukify build --output="$OUT" --stub="$STUB" --linux="$LINUX" "${INITRDS[@]/#/--initrd=}" \
    --uname="$VERSION" --os-release=@"$OS_RELEASE" --cmdline="${CMDLINE[*]}"
