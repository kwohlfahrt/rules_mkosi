#!/usr/bin/bash

set -eu
# An unmatched glob (e.g. usr/lib/modules/* on a kernel-less root) should
# iterate zero times, not once with the literal pattern
shopt -s nullglob

ARGS=()
EXTRAS=()
FILTER_ARGS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --release) RELEASE=$2; shift;;
        --extra) EXTRAS+=("$2"); shift;;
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

mkdir -p "$root"/usr/local/lib/tmpfiles.d
echo "f /etc/security/namespace.conf - - - -" > "$root"/usr/local/lib/tmpfiles.d/user.conf
echo "f /etc/authselect/authselect.conf - - - - local" >> "$root"/usr/local/lib/tmpfiles.d/user.conf

mkdir -p "$root"/usr/lib/credstore/
echo "us" > "$root"/usr/lib/credstore/firstboot.keymap
echo "UTC" > "$root"/usr/lib/credstore/firstboot.timezone

systemd-firstboot --root="$root" --force --timezone=UTC --keymap=us

for extra in "${EXTRAS[@]}"; do
    tar -xf "$extra" -C "$root"
done

"$FILTER_SCRIPT" "$root" "${FILTER_ARGS[@]}"

tar -cf "$OUT" -C "$root" .
cp "$root"/usr/lib/os-release "$RELEASE"
