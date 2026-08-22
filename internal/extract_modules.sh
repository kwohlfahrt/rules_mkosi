#!/usr/bin/bash

set -eu

ARGS=()
EXTRAS=()
FILTER_ARGS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --stub) STUB=$2; shift;;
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

tar -tf "$ROOT" \
    | grep -x -E "./lib|./usr/lib/(modules|firmware|systemd/boot/efi)/" \
    | tar -xf "$ROOT" -C "$root" -T -

mapfile -t STUBS < <(find "$root"/usr/lib/systemd/boot/efi -name "linux*.efi.stub")
if [[ ${#STUBS[@]} -ne 1 ]]; then
    echo "Expected exactly one EFI stub, found ${STUBS[@]}" >&2
    exit 1
fi

mv "${STUBS[0]}" "$STUB"
rm -r "$root"/usr/lib/systemd

mapfile -t KERNELS < <(find "$root"/usr/lib/modules/ -name "vmlinuz")
if [[ ${#KERNELS[@]} != 1 ]]; then
    echo "Expected exactly one kernel, found ${#KERNELS[@]}" >&2
    exit 1
fi
basename "$(dirname "${KERNELS[0]}")" > "$VERSION"

"$FILTER_SCRIPT" "$root" "${FILTER_ARGS[@]}"

mv "${KERNELS[0]}" "$IMAGE"
tar -cf "$MODULES" -C "$root" ./usr
