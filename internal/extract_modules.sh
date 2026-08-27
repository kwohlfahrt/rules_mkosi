#!/usr/bin/bash

set -eu

ARGS=()
EXTRAS=()
FILTER_ARGS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --version) VERSION=$2; shift;;
        --image) IMAGE=$2; shift;;
        --modules) MODULES=$2; shift;;
        --module|--firmware) FILTER_ARGS+=("$1" "$2"); shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
ROOT="${ARGS[0]}"

root=$(mktemp -d)

tar -xf "$ROOT" -C "$root"
ln -s "$root"/usr/lib "$root"/lib

mapfile -t KERNELS < <(find "$root"/usr/lib/modules/ -name "vmlinuz")
if [[ ${#KERNELS[@]} != 1 ]]; then
    echo "Expected exactly one kernel, found ${#KERNELS[@]}" >&2
    exit 1
fi
basename "$(dirname "${KERNELS[0]}")" > "$VERSION"

"$FILTER_SCRIPT" "$root" "${FILTER_ARGS[@]}"

mv "${KERNELS[0]}" "$IMAGE"
tar -cf "$MODULES" -C "$root" ./usr
