#!/usr/bin/bash

set -eu

SYSEXTS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --service) SERVICE=$2; shift;;
        --depmod-service) DEPMOD_SERVICE=$2; shift;;
        --conf) CONF=$2; shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) SYSEXTS+=("$1");;
    esac
    shift
done

if [[ ${#SYSEXTS[@]} -lt 1 ]]; then echo "No sysexts specified" >&2; exit 1; fi

root=$(mktemp -d)

mkdir -p "$root"/usr/share/extensions
cp -t "$root"/usr/share/extensions "${SYSEXTS[@]}"

mkdir -p "$root"/usr/lib/systemd/system/
cp "$CONF" "$root"/usr/lib/systemd/sysext.conf
cp -t "$root"/usr/lib/systemd/system/ "$SERVICE" "$DEPMOD_SERVICE"

instances=()
for sysext in "$root"/usr/share/extensions/*; do
    instances+=($(basename "$sysext" .raw))
done
mkdir -p "$root"/usr/lib/systemd/system-preset
cat <<EOF > "$root"/usr/lib/systemd/system-preset/50-mkosi-sysext.preset
enable sysext-depmod.service
enable link-sysext@.service ${instances[@]}
EOF

tar -cf "$OUT" -C "$root" .
