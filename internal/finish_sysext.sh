#!/usr/bin/bash

set -eu

ARGS=()
EXTRAS=()
FILTER_ARGS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --extra) EXTRAS+=("$2"); shift;;
        --module|--firmware) FILTER_ARGS+=("$1" "$2"); shift;;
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
ln -s usr/lib "$root"/lib

rm -rf "$root"/usr/lib/sysimage/rpm
rm -f "$root"/usr/lib/os-release

"$FILTER_SCRIPT" "$root" "${FILTER_ARGS[@]}"

# Clean up any non-modules files, otherwise `depmod` output clobbers the base
# indices and modules don't load.
find "$root"/usr/lib/modules -mindepth 1 -depth \
    \( \( ! -type d ! -name '*.ko*' \) -o \( -type d -empty \) \) -delete

tar -cf "$OUT" -C "$root" .
