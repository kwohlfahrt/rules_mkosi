"""Providers for intermediate stages."""

KernelInfo = provider(
    doc = "Kernel version metadata",
    fields = {
        "image": "The kernel image file",
        "stub": "The EFI stub file",
        "modules": "Directory containing modules for the kernel image",
        "version": "File containing the kernel's uname",
    },
)

RootInfo = provider(
    doc = "Information about a filesystem root",
    fields = {
        "os_release": "The `/etc/os-release` file, for sysext compatibility",
    },
)

ImageInfo = provider(
    doc = "Assembled image info",
    fields = {
        "bootable": "Whether the image contains an EFI",
        "hashes": "File containing the partition hashes",
        "partitions": "Directory containing the split partitions",
        "sector_size": "Disk image sector size",
    },
)

RpmsInfo = provider(
    doc = "Metadata for a collection of RPMs",
    fields = {"lock": "The lockfile used to generate the RPMs"},
)
