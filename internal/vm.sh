#!/usr/bin/env bash
# Boot a rules_mkosi disk image under qemu.
#
# Usage: vm.sh IMG [options] [-- extra qemu args]

set -eu
shopt -s nullglob

if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then
    echo "bash >= 4.4 required (macOS: brew install bash)" >&2
    exit 1
fi

ARGS=()
HOST_ARCH=$(uname -m)
DISK_BUS=virtio-blk
declare -A CREDENTIALS=()
CMDLINE_EXTRA=()
QEMU_ARGS=()
declare -A SYSUPDATES=()

# Normalise `uname -m` to qemu names
case $HOST_ARCH in
    arm64) HOST_ARCH=aarch64;;
    amd64) HOST_ARCH=x86_64;;
esac

ARCH="$HOST_ARCH"
while [[ $# -gt 0 ]]; do
    case $1 in
        --arch) ARCH="$2"; shift;;
        --disk-size) DISK_SIZE="$2"; shift;;
        --disk-bus) DISK_BUS="$2"; shift;;
        --credential) CREDENTIALS[$2]="$3"; shift 2;;
        --cmdline-extra) CMDLINE_EXTRA+=("$2"); shift;;
        --root-password) ROOT_PASSWORD="$2"; shift;;
        --tpm) TPM=1;;
        --sysupdate) SYSUPDATES[$2]="$3"; shift 2;;
        --) shift; QEMU_ARGS=("$@"); break;;
        -*) echo "Unknown option '$1'" >&2; exit 1;;
        *) ARGS+=("$1")
    esac
    shift
done

IMAGE="${ARGS[0]}"
QEMU_ARGS=("${ARGS[@]:1}" "${QEMU_ARGS[@]}")

# Bazel sets TEST_TMPDIR for tests; otherwise make our own.
if [[ -n "${TEST_TMPDIR:-}" ]]; then
    WORK=$(mktemp -d "$TEST_TMPDIR"/vm.XXXXXX)
else
    WORK=$(mktemp -d)
fi
# Unix socket paths are limited to ~100 bytes, which $WORK can exceed (e.g.
# under TEST_TMPDIR), so sockets get a short directory of their own.
SOCKETS=$(mktemp -d)
trap 'pkill -P $$ || true; rm -rf "$WORK" "$SOCKETS"' EXIT

# Each update server listens on a socket of its own, so that VMs can run in
# parallel. qemu runs `nc` for every connection the guest makes to the address.
FWDS=()
for address in "${!SYSUPDATES[@]}"; do
    socket=$SOCKETS/sysupdate-${address//[.:]/-}
    "${SYSUPDATES[$address]}" --socket "$socket" &
    FWDS+=("guestfwd=tcp:$address-cmd:nc -U $socket")
done

QEMU=qemu-system-$ARCH
if [[ "$HOST_ARCH" == "$ARCH" ]]; then
    HOST_OS=$(uname -s)
    case $HOST_OS in
        Darwin) ACCEL=hvf;;
        Linux) ACCEL=kvm;;
        *) echo "Unsupported host OS: $HOST_OS" >&2; exit 1;;
    esac
    # e.g. GitHub's arm64 runners, which have no /dev/kvm
    if [[ $ACCEL == "kvm" && ! ( -r /dev/kvm && -w /dev/kvm ) ]]; then
        ACCEL=tcg
        echo "Cannot access /dev/kvm, falling back to emulation" >&2
    fi
else
    ACCEL=tcg
fi
if [[ $ACCEL != tcg ]]; then CPU=host; else CPU=max; fi

# Find the UEFI firmware from qemu's firmware descriptors, as each distribution
# names and places the files differently.
DESCRIPTORS=( "$(dirname "$(command -v "$QEMU")")"/../share/qemu/firmware/*.json )
# With no files, yq would read stdin instead.
if [[ ${#DESCRIPTORS[@]} -eq 0 ]]; then
    echo "No firmware descriptors found." >&2; exit 1
fi
# yq evaluates each file on its own, so every match prints two lines.
readarray -t FIRMWARE_FILES < <(arch=$ARCH yq --no-doc -p json -o yaml '
    select(
        (."interface-types" | any_c(. == "uefi"))
        and .mapping.device == "flash"
        and .mapping."nvram-template" != null
        and (.targets | any_c(.architecture == strenv(arch)))
        and ((.features // []) | any_c(. == "secure-boot" or . == "requires-smm") | not)
    )
    | (.mapping.executable.filename, .mapping."nvram-template".filename)
' "${DESCRIPTORS[@]}" | head -n 2)
if [[ ${#FIRMWARE_FILES[@]} -ne 2 ]]; then
    echo "No UEFI firmware descriptor for $ARCH in ${DESCRIPTORS[*]}" >&2
    exit 1
fi
FIRMWARE=${FIRMWARE_FILES[0]}
VARS=${FIRMWARE_FILES[1]}

case $ARCH in
    aarch64)
        MACHINE=virt
        TPM_DEVICE=tpm-tis-device
        ;;
    x86_64)
        MACHINE=q35
        TPM_DEVICE=tpm-tis
        ;;
    *) echo "Unsupported architecture '$ARCH'" >&2; exit 1;;
esac

DISK=$WORK/disk.qcow2
qemu-img create -q -f qcow2 -F raw -b "$(realpath "$IMAGE")" "$DISK" "$DISK_SIZE"

ARGS=(
    -machine "$MACHINE,accel=$ACCEL"
    -cpu "$CPU"
    -display none -serial mon:stdio
    -uuid $(uuidgen)
    -drive "if=pflash,format=raw,file=$FIRMWARE,readonly=on"
    -drive "if=pflash,format=raw,file=$VARS,snapshot=on"
    -drive "if=none,id=disk0,format=qcow2,file=$DISK"
    -device pvpanic-pci -action panic=exit-failure
)

NIC="user,model=virtio-net-pci"
for fwd in "${FWDS[@]}"; do NIC+=",$fwd"; done
ARGS+=(-nic "$NIC")

case $DISK_BUS in
    virtio-blk) ARGS+=(-device virtio-blk,drive=disk0);;
    virtio-scsi) ARGS+=(-device virtio-scsi-pci,id=scsi0 -device scsi-hd,drive=disk0,bus=scsi0.0);;
    *) echo "Unsupported disk bus '$DISK_BUS'" >&2; exit 1;;
esac

for name in "${!CREDENTIALS[@]}"; do
    file=${CREDENTIALS[$name]}
    [[ -e $file ]] || { echo "Credential file '$file' does not exist" >&2; exit 1; }
    ARGS+=(-smbios "type=11,value=io.systemd.credential.binary:$name=$(base64 < "$file" | tr -d '\n')")
done
if [[ -v ROOT_PASSWORD ]]; then
    ARGS+=(-smbios "type=11,value=io.systemd.credential:passwd.hashed-password.root=$(openssl passwd -6 "$ROOT_PASSWORD")")
fi
if [[ ${#CMDLINE_EXTRA[@]} -gt 0 ]]; then
    # qemu option values escape commas by doubling them.
    CMDLINE="${CMDLINE_EXTRA[*]}"
    ARGS+=(-smbios "type=11,value=io.systemd.stub.kernel-cmdline-extra=${CMDLINE//,/,,}")
fi

if [[ -v TPM ]]; then
    TPM_DIR=$WORK/tpm
    mkdir "$TPM_DIR"
    TPM_SOCK=$SOCKETS/tpm
    swtpm socket --tpm2 --tpmstate "dir=$TPM_DIR" --ctrl "type=unixio,path=$TPM_SOCK" &
    SWTPM_PID="$!"
    while kill -0 "$SWTPM_PID" && [[ ! -e "$TPM_SOCK" ]]; do sleep 0.1; done
    if [[ ! -e "$TPM_SOCK" ]]; then
        echo "swtpm failed to start" >&2
        exit 1
    fi
    ARGS+=(
        -chardev "socket,id=chrtpm,path=$TPM_SOCK"
        -tpmdev emulator,id=tpm0,chardev=chrtpm
        # PPI is a 4K MMIO region, which hvf rejects on 16K-page hosts.
        -device "$TPM_DEVICE",tpmdev=tpm0,ppi=off
    )

fi

echo "Booting $IMAGE ($ARCH, $ACCEL, $DISK_BUS)" >&2
# Not exec'd, so the EXIT trap cleans up the work directory and swtpm.
"$QEMU" "${ARGS[@]}" "${QEMU_ARGS[@]}"
