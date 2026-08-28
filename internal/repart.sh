#!/usr/bin/bash

set -eu
shopt -s nullglob

ARGS=()
EXTRAS=()
DEFINITIONS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT="$2"; shift;;
        --partitions) PARTITIONS="$2"; shift;;
        --hashes) HASHES="$2"; shift;;
        --extra) EXTRAS+=("$2"); shift;;
        --definitions) DEFINITIONS+=("$2"); shift;;
        --sector-size) SECTOR_SIZE="$2"; shift;;
        --base) BASE="$2"; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
ROOT="${ARGS[0]}"

root=$(mktemp -d)
for tar in "$ROOT" "${EXTRAS[@]}"; do
    tar -C "$root" -xf "$tar"
done

if [[ -v BASE ]]; then install "$BASE" "$OUT"; fi

if [[ -d "$root"/efi/EFI/Linux ]]; then
    # $SYSTEMD_ESP_PATH skips the FAT/GPT validation that --esp-path performs;
    SYSTEMD_ESP_PATH=/efi bootctl install --root="$root" \
        --install-source=image --variables=no --random-seed=no
    cp -r -t "$PARTITIONS" "$root"/efi/EFI/Linux/.
else
    defer=esp
fi

if [[ -e "$OUT" ]]
then empty=refuse
else empty=create
fi

systemd-repart --empty="$empty" --size=auto --dry-run=no \
    --offline=yes --discard=yes --no-pager --json=pretty \
    --sector-size="$SECTOR_SIZE" "${DEFINITIONS[@]/#/--definitions=}" \
    --root="$root" --copy-source="$root" ${defer+--defer-partitions=$defer} \
    --split=yes "$OUT" > "$HASHES"

mv -t "$PARTITIONS" "$(dirname "$OUT")/$(basename "$OUT" .raw)".*.raw
