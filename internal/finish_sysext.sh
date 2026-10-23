#!/usr/bin/bash

set -eu

ARGS=()
EXTRAS=()
FILTER_ARGS=()
DEFINITIONS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --os-release) OS_RELEASE=$2; shift;;
        --arch) ARCH=$2; shift;;
        --name) NAME=$2; shift;;
        --definitions) DEFINITIONS+=("$2"); shift;;
        --extra|--modules) EXTRAS+=("$2"); shift;;
        --module|--firmware) FILTER_ARGS+=("$1" "$2"); shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
ROOT="${ARGS[0]}"

root=$(mktemp -d)
for tar in "$ROOT" "${EXTRAS[@]}"; do
    tar -xf "$tar" -C "$root"
done
ln -s "$root"/usr/lib "$root"/lib

rm -rf "$root"/usr/lib/sysimage/rpm
rm -f "$root"/usr/lib/os-release

ext_release="$root"/usr/lib/extension-release.d/extension-release."$NAME"
mkdir -p $(dirname "$ext_release")
(
    . "$OS_RELEASE"
    echo ID=$ID
    echo VERSION_ID=$VERSION_ID
    echo ARCHITECTURE="$ARCH"
    # TODO: Use EXTENSION_RESTART_UNITS= in systemd >= v262
    echo EXTENSION_RELOAD_MANAGER=1
) >> "$ext_release"

"$FILTER_SCRIPT" "$root" "${FILTER_ARGS[@]}"

# Clean up any non-modules files, otherwise `depmod` output clobbers the base
# indices and modules don't load.
find "$root"/usr/lib/modules -mindepth 1 -depth \
    \( \( ! -type d ! -name '*.ko*' \) -o \( -type d -empty \) \) -delete

systemd-repart --offline=yes --no-pager --empty=create --size=auto --seed=random \
    --definitions=/usr/lib/systemd/repart/definitions/sysext.repart.d \
    "${DEFINITIONS[@]/#/--definitions=}" --exclude-partitions=root-verity-sig \
    --copy-source="$root" "$OUT"
