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
        "os_release_flags": "Bazel-level attributes injected into `os_release`, for templating outputs",
        "os_release": "The `/etc/os-release` file, for sysext compatibility",
        "modules": "The original kernel and modules, before filtering",
        "efi": "The EFI stub",
    },
)

ImageInfo = provider(
    doc = "Assembled image info",
    fields = {
        "name": "The name the partitions should be served at",
        "hashes": "File containing the partition hashes",
        "partitions": "Directory containing the split partitions",
        "sector_size": "Disk image sector size",
    },
)

RpmsInfo = provider(
    doc = "Metadata for a collection of RPMs",
    fields = {"lock": "The lockfile used to generate the RPMs"},
)
