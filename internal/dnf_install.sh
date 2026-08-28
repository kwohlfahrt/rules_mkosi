#!/usr/bin/bash

set -eu
shopt -s nullglob

RPMS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) RPMS+=("$1");;
    esac
    shift
done

root=$(mktemp -d)
rpm --install --root="$root" --nodeps --noorder --noscripts "${RPMS[@]}"

[[ -e "$root"/usr/sbin ]] || ln -s bin "$root"/usr/sbin
for modules_dir in "$root"/usr/lib/modules/*; do
    chroot "$root" depmod $(basename "$modules_dir")
done

tar -cf "$OUT" -C "$root" .
