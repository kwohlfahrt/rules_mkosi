#!/usr/bin/bash

set -eu

SYSEXTS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --extra) EXTRA=$2; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) SYSEXTS+=("$1");;
    esac
    shift
done

if [[ ${#SYSEXTS[@]} -lt 1 ]]; then
    tar -cf "$OUT" -T /dev/null
    exit 0
fi

root=$(mktemp -d)

mkdir -p "$root"/usr/share/extensions
cp -t "$root"/usr/share/extensions "${SYSEXTS[@]}"
cp -r -t "$root" "$EXTRA"/.

instances=()
for sysext in "$root"/usr/share/extensions/*; do
    instances+=($(basename "$sysext" .raw))
done
mkdir -p "$root"/usr/lib/systemd/system-preset
cat <<EOF > "$root"/usr/lib/systemd/system-preset/50-mkosi-sysext.preset
enable sysext-depmod.service
enable sysext-sysusers.service
enable link-sysext@.service ${instances[@]}
EOF

tar -cf "$OUT" -C "$root" .
