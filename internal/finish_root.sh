#!/usr/bin/bash

set -eu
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
        --image-id) IMAGE_ID=$2; shift;;
        --image-version) IMAGE_VERSION=$2; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
ROOT="${ARGS[0]}"

root=$(mktemp -d)
for tar in "$ROOT" "${EXTRAS[@]}"; do
    tar -xf "$tar" -C "$root"
done

if [[ -v IMAGE_ID ]]; then echo "IMAGE_ID=$IMAGE_ID" >> "$root"/usr/lib/os-release; fi
if [[ -v IMAGE_VERSION ]]; then echo "IMAGE_VERSION=$IMAGE_VERSION" >> "$root"/usr/lib/os-release; fi

mkdir -p "$root"/usr/local/lib/tmpfiles.d
cat <<EOF > "$root"/usr/local/lib/tmpfiles.d/user.conf
f /etc/security/namespace.conf - - - -
f /etc/authselect/authselect.conf - - - - local
EOF

mkdir -p "$root"/usr/lib/credstore/
echo "us" > "$root"/usr/lib/credstore/firstboot.keymap
echo "UTC" > "$root"/usr/lib/credstore/firstboot.timezone
echo -n "!" > "$root"/usr/lib/credstore/passwd.hashed-password.root

systemd-firstboot --root="$root" --force --timezone=UTC --keymap=us

"$FILTER_SCRIPT" "$root" "${FILTER_ARGS[@]}"

tar -cf "$OUT" -C "$root" .
cp "$root"/usr/lib/os-release "$RELEASE"
