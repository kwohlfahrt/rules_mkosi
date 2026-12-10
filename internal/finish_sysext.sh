#!/usr/bin/bash

set -eu

ARGS=()
EXTRAS=()
FILTER_ARGS=()
DEFINITIONS=()
declare -A SYSEXT_RELEASE
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --os-release) OS_RELEASE=$2; shift;;
        --release) RELEASE=$2; shift;;
        --arch) ARCH=$2; shift;;
        --name) NAME=$2; shift;;
        --seed) SEED=$2; shift;;
        --definitions) DEFINITIONS+=("$2"); shift;;
        --extra) EXTRAS+=("$2"); shift;;
        --module|--firmware) FILTER_ARGS+=("$1" "$2"); shift;;
        --sysext-release) SYSEXT_RELEASE["$2"]=$3; shift 2;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
if [[ -v ARGS[0] ]]; then EXTRAS=("${ARGS[0]}" "${EXTRAS[@]}"); fi

root=$(mktemp -d)
for tar in "${EXTRAS[@]}"; do
    tar -xf "$tar" -C "$root"
done
ln -s "$root"/usr/lib "$root"/lib

rm -rf "$root"/usr/lib/sysimage/rpm
rm -f "$root"/usr/lib/os-release

ext_release="$root"/usr/lib/extension-release.d/extension-release."$NAME"
mkdir -p $(dirname "$ext_release")
if [[ -v OS_RELEASE ]]; then
    ( . "$OS_RELEASE"; echo ID=$ID; echo VERSION_ID=$VERSION_ID; ) >> "$ext_release"
fi
echo ARCHITECTURE="$ARCH" >> "$ext_release"
for key in "${!SYSEXT_RELEASE[@]}"; do
  echo "$key=${SYSEXT_RELEASE[$key]}" >> "$ext_release"
done

"$FILTER_SCRIPT" "$root" "${FILTER_ARGS[@]}"

# Clean up any non-modules files, otherwise `depmod` output clobbers the base
# indices and modules don't load.
find "$root"/usr/lib/modules -mindepth 1 -depth \
    \( \( ! -type d ! -name '*.ko*' \) -o \( -type d -empty \) \) -delete

systemd-repart --offline=yes --no-pager --empty=create \
    --size=auto --seed="$SEED" --architecture="$ARCH" \
    --definitions=/usr/lib/systemd/repart/definitions/sysext.repart.d \
    "${DEFINITIONS[@]/#/--definitions=}" --exclude-partitions=root-verity-sig \
    --copy-source="$root" "$OUT"

cp "$ext_release" "$RELEASE"
