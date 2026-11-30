#!/usr/bin/bash

# Unpack the toolchain RPMs into a plain directory. This runs with the exec
# platform's own rpm, because the toolchain does not exist yet.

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

rpm --install --root="$root" --nodeps --noorder --noscripts "${RPMS[@]}"

# Clean up dangling symlinks
rm -rf "$root"/usr/tmp "$root"/usr/lib/environment.d "$root"/usr/lib/.build-id

# Round-trip via tar to avoid chown/chmod errors when unpacking into MacOS/Docker VFS
tar -c --mode='u+rw' -C "$root" usr/ | tar -x --no-same-owner --no-same-permissions -C "$OUT"
