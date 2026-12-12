#!/usr/bin/bash

set -eu

ARGS=()
DEFINITIONS=()
declare -A SYSEXT_RELEASE=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --release) RELEASE=$2; shift;;
        --arch) ARCH=$2; shift;;
        --seed) SEED=$2; shift;;
        --name) NAME=$2; shift;;
        --definitions) DEFINITIONS+=("$2"); shift;;
        --os-release) OS_RELEASE=$2; shift;;
        --sysext-release) SYSEXT_RELEASE["$2"]=$3; shift 2;;
        --ext-type) EXT_TYPE=$2; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi

root=$(mktemp -d)
tar -C "$root" -xf "${ARGS[0]}"

rm -f "$root"/{etc,usr/lib}/os-release
case $EXT_TYPE in
    sysext) ext_release="$root"/usr/lib/extension-release.d/extension-release."$NAME";;
    confext) ext_release="$root"/etc/extension-release.d/extension-release."$NAME";;
    *) echo "Unknown extension type $EXT_TYPE"; exit 1;;
esac

mkdir -p $(dirname "$ext_release")
if [[ -v OS_RELEASE ]]; then
    (
        . "$OS_RELEASE"
        [[ -v SYSEXT_RELEASE["ID"] ]] || echo ID=$ID
        [[ -v SYSEXT_RELEASE["VERSION_ID"] ]] || echo VERSION_ID=$VERSION_ID
    ) >> "$ext_release"
fi
for key in "${!SYSEXT_RELEASE[@]}"; do
  echo "$key=${SYSEXT_RELEASE[$key]}" >> "$ext_release"
done

systemd-repart --offline=yes --no-pager --empty=create \
    --size=auto --seed="$SEED" --architecture="$ARCH" \
    --definitions=/usr/lib/systemd/repart/definitions/"$EXT_TYPE".repart.d \
    "${DEFINITIONS[@]/#/--definitions=}" --exclude-partitions=root-verity-sig \
    --copy-source="$root" "$OUT"

cp "$ext_release" "$RELEASE"
