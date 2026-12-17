#!/usr/bin/bash

set -euo pipefail
shopt -s nullglob

RPMS=()
KEYS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --key) KEYS+=("$2"); shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) RPMS+=("$1");;
    esac
    shift
done

root=$(mktemp -d)

# rpm verifies against the keyring of the root it installs into
if [[ "${#KEYS[@]}" -gt 0 ]]; then
    rpmkeys --root="$root" --import "${KEYS[@]}"
fi

if [[ "${#RPMS[@]}" -gt 0 ]]; then
    # The sandbox can't change file owners, so everything ends up as root:root.
    # That is unsafe for setuid/setgid executables, so refuse those.
    files=$(
        rpm -qp --nosignature \
            --qf '[%{FILEMODES:perms} %{FILEUSERNAME}:%{FILEGROUPNAME} %{=NAME} %{FILENAMES}\n]' \
            "${RPMS[@]}"
    )
    if grep -P '^-\S*[sS]\S* (?!root:root )' <<< "$files" >&2; then
        echo "ERROR: setuid/setgid executables must be owned by root:root" >&2
        exit 1
    fi

    rpm --install --ignorearch --root="$root" --nodeps --noorder --noscripts "${RPMS[@]}"
fi

if [[ -e "$root"/usr/bin && ! -e "$root"/usr/sbin ]]; then
    ln -s bin "$root"/usr/sbin
fi

for modules_dir in "$root"/usr/lib/modules/*; do
    depmod -b "$root" $(basename "$modules_dir")
done

tar -cf "$OUT" -C "$root" .
