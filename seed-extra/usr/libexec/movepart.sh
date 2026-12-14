#!/usr/bin/bash

set -euo pipefail

src=$(findmnt --noheadings --output SOURCE /sysusr/usr)
disk=$(
    lsblk --inverse --json --output PATH,TYPE "$src" \
    | jq -e -r 'first(.. | objects | select(.type == "disk") | .path)'
)

rc=0
dev=$(sfdisk --json "$disk" | jq -e -r '
    .partitiontable.partitions[]
    | select(.name == "seed")
    | .node
') || rc=$?
case $rc in
    0) ;;
    4) exit 0;; # Seed partition already removed
    *) exit "$rc";;
esac

nr=$(cat /sys/class/block/"$(basename "$dev")"/partition)

# Required, for the disk size to be correct in the subsequent query
sfdisk --no-reread --no-tell-kernel --lock --relocate gpt-bak-std "$disk"
# Don't bother with alignment, this is temporary
offset=$(sfdisk --json "$disk" | jq -r '
    .partitiontable | . as $t | .partitions[]
    | select(.name == "seed") | $t.lastlba + 1 - .size - .start
')

if [[ "$offset" -gt 0 ]]; then
    udevadm lock --device="$disk" sh -eu -c '
        sfdisk --no-reread --no-tell-kernel --move-data -N "$2" "$1" <<< "$3"
        partx --update "$1"
    ' sh "$disk" "$nr" "+$offset"
fi

mkdir -p /sysusr/seed
mount "$dev" /sysusr/seed
systemd-repart --dry-run=no --defer-partitions=home "$@"
umount /sysusr/seed

udevadm lock --device="$disk" sh -eu -c '
    sfdisk --no-reread --no-tell-kernel --delete "$1" "$2"
    partx --delete --nr "$2" "$1"
' sh "$disk" "$nr"

# Ensure udev has finished processing the removal. Otherwise, `/home` is
# sometimes missing from the booted VM.
udevadm settle --timeout=10
