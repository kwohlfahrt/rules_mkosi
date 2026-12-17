#!/usr/bin/bash

set -eu
shopt -s nullglob

SPLIT=no
ARGS=()
EXTRAS=()
declare -A UKIS=()
DEFINITIONS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --hashes) HASHES="$2"; shift;;
        --extra) EXTRAS+=("$2"); shift;;
        --uki) UKIS[$2]="$3"; shift 2;;
        --definitions) DEFINITIONS+=("$2"); shift;;
        --sector-size) SECTOR_SIZE="$2"; shift;;
        --base) BASE="$2"; shift;;
        --seed) SEED="$2"; shift;;
        --arch) ARCH="$2"; shift;;
        --split) SPLIT=yes;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
if [[ -v ARGS[0] ]]; then EXTRAS=("${ARGS[0]}" "${EXTRAS[@]}"); fi

root=$(mktemp -d)
for tar in "${EXTRAS[@]}"; do
    tar -C "$root" -xf "$tar"
done

if [[ -v BASE ]]; then
    install "$BASE" "$OUT"
    empty=refuse
else
    empty=create
fi

if [[ "${#UKIS[@]}" -gt 0 ]]; then
    mkdir -p "$root"/efi/EFI/Linux
    for uki_name in "${!UKIS[@]}"; do
        cp "${UKIS[$uki_name]}" "$root"/efi/EFI/Linux/"$uki_name".efi
    done
    # $SYSTEMD_ESP_PATH skips the FAT/GPT validation that --esp-path performs;
    SYSTEMD_ESP_PATH=/efi bootctl install --root="$root" \
        --install-source=image --all-architectures --variables=no --random-seed=no
else
    defer=esp
fi

systemd-repart --empty="$empty" --size=auto --dry-run=no \
    --offline=yes --discard=yes --no-pager --json=pretty --architecture="$ARCH" \
    ${SECTOR_SIZE+--sector-size="$SECTOR_SIZE"} --seed="$SEED" \
    ${defer+--defer-partitions="$defer"} "${DEFINITIONS[@]/#/--definitions=}" \
    --split="$SPLIT" --root="$root" --copy-source="$root" \
    "$OUT" > "$HASHES"

base=${OUT%.raw}
for f in "$base".*.raw; do
    mv "$f" "$base/${f#"$base".}"
done
