#!/usr/bin/env bash

# Unpack the toolchain RPMs into a plain directory, with bsdtar. The toolchain
# does not exist yet, so this runs directly on the host (which may be macOS,
# with Bash 3.2).

set -euo pipefail

RPMS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) RPMS+=("$1");;
    esac
    shift
done

EXCLUDES=(
    # Dangling symlinks, which Bazel rejects
    --exclude './usr/tmp'
    --exclude './usr/lib/environment.d'
    --exclude './usr/lib/.build-id'
    # Large, and not needed
    --exclude './usr/share/locale'
)

# Unpack RPMs one by one. Merging them into one archive (with `@file.rpm`)
# silently truncates hard-linked files.
for rpm in "${RPMS[@]}"; do
    # libgcc installs to /lib64, and relies on that being a symlink to /usr/lib64
    "$TAR" -xf "$rpm" -C "$OUT" --no-same-owner --no-same-permissions \
        -s '|^\./lib64/|./usr/lib64/|' "${EXCLUDES[@]}"
    # Some packages have `/usr/lib` read-only - real RPM runs with
    # `CAP_DAC_OVERRIDE`, so it doesn't matter there.
    find "$OUT" -type d ! -perm -u+w -exec chmod u+w {} +
done

# The sandbox only uses /usr, and builds the rest (/etc, /lib64, ...) itself.
find "$OUT" -mindepth 1 -maxdepth 1 ! -name usr -exec rm -rf {} +
