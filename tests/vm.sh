#!/bin/bash

set -eu

# Bazel sets TEST_TMPDIR, but set it ourselves for interactive debugging
if [[ -z "${TEST_TMPDIR:-}"  ]]; then
	TEST_TMPDIR=$(mktemp -d)
	trap 'rm -r "$TEST_TMPDIR"' EXIT
fi

read -r -d '' TEST_UNIT <<EOF || true
[Service]
Type=exec
StandardOutput=file:/dev/virtio-ports/test.result
ExecStart=systemctl is-system-running --wait
ExecStopPost=systemctl poweroff
EOF

read -r -d '' SYSEXT_TEST_UNIT <<EOF || true
[Service]
Type=oneshot
ExecStart=nft list tables
EOF

read -r -d '' TEST_DROPIN <<EOF || true
[Unit]
Wants=vm-test.service
Wants=sysext-test.service
EOF

ARGS=(
	-smbios
	type=11,value=io.systemd.credential:passwd.plaintext-password.root=root
)

MODE=$1; shift
case $MODE in
	"test")
		TEST_UNIT=$(base64 <<< "$TEST_UNIT" | tr -d '\n')
		SYSEXT_TEST_UNIT=$(base64 <<< "$SYSEXT_TEST_UNIT" | tr -d '\n')
		TEST_DROPIN=$(base64 <<< "$TEST_DROPIN" | tr -d '\n')
		ARGS+=(
			-smbios
			type=11,value=io.systemd.credential.binary:systemd.extra-unit.vm-test.service="$TEST_UNIT"
			-smbios
			type=11,value=io.systemd.credential.binary:systemd.extra-unit.sysext-test.service="$SYSEXT_TEST_UNIT"
			-smbios
			type=11,value=io.systemd.credential.binary:systemd.unit-dropin.multi-user.target="$TEST_DROPIN"
		);;
	"interactive") ;;
	*) echo "Unexpected mode '$MODE'!" >&2; exit 1;;
esac

SNAPSHOT="$TEST_TMPDIR"/vm.img

EFI_DIR=$(dirname $(which qemu-system-aarch64))/../share/qemu

cp -c "$1" "$SNAPSHOT"
chmod ug+w "$SNAPSHOT"
truncate -s 4G "$SNAPSHOT"

qemu-system-aarch64 \
	-machine virt,accel=hvf \
	-cpu host -m 2G \
	-display none -serial mon:stdio \
	-blockdev driver=file,node-name=root,filename="$SNAPSHOT" \
	-device virtio-blk,drive=root \
	-drive if=pflash,format=raw,file="$EFI_DIR/edk2-aarch64-code.fd",readonly=on \
	-drive if=pflash,format=raw,file="$EFI_DIR/edk2-arm-vars.fd",snapshot=on \
	-device virtio-serial \
	-chardev file,id=result,path=$TEST_TMPDIR/result.txt \
	-device virtserialport,chardev=result,name=test.result \
	-device pvpanic-pci -action panic=exit-failure \
	-nic user,model=virtio-net-pci \
	-usb -device qemu-xhci -device usb-kbd \
	"${ARGS[@]}"

if [[ $MODE == "test" ]]; then
	grep running "$TEST_TMPDIR"/result.txt
fi
