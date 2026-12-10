#!/usr/bin/bash

set -eu

ARGS=()
EXTRAS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --init) INIT=1;;
        --extra) EXTRAS+=("$2"); shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi

root=$(mktemp -d)
for tar in "${ARGS[0]}" "${EXTRAS[@]}"; do
    tar -xf "$tar" -C "$root"
done

if [[ -v INIT ]]; then
    [[ -e "$root"/usr/lib/systemd/system ]] || { echo "missing /usr/lib/systemd" >&2; exit 1; }
    ln -sf usr/lib/systemd/systemd "$root"/init
    ln -sf os-release "$root"/etc/initrd-release

    systemd-sysusers --root="$root"
fi

(cd "$root" && find .) \
    | cpio --create --format=newc --quiet \
        --reproducible --renumber-inodes --owner=0:0 \
        --directory "$root" \
    | zstd > "$OUT"
