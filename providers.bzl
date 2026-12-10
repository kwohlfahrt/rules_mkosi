"""Providers for intermediate stages."""

KernelInfo = provider(
    doc = "Kernel version metadata",
    fields = {
        "image": "The kernel image file",
        "stub": "The EFI stub file",
        "modules": "Directory containing modules for the kernel image",
        "version": "File containing the kernel's uname",
        "arch": "The kernel's machine architecture",
    },
)

RootInfo = provider(
    doc = "Information about a filesystem root",
    fields = {
        "os_release_flags": "Bazel-level attributes injected into `os-release`, for templating outputs",
        "os_release": "The `/etc/os-release` file, for sysext compatibility",
        "modules": "The original kernel and modules, before filtering",
        "efi": "The EFI stub",
    },
)

ImageInfo = provider(
    doc = "Assembled image info",
    fields = {
        "hashes": "File containing the partition hashes",
        "sector_size": "Disk image sector size",
    },
)

SysextRootInfo = provider(
    doc = "Information about a sysext filesystem root",
    fields = {
        "os_release_flags": "The parent OS release flags",
        "os_release": "The parent `os-release` file",
    },
)

SysextInfo = provider(
    doc = "Assembled sysext info",
    fields = {
        "name": "The name of the sysext (as in `extension-release.<name>`)",
        "version": "The version of the sysext",
        "os_release_flags": "The parent OS release flags",
        "sysext_release_flags": "The sysext version flags",
        "sysext_release": "The extension-release file",
    },
)

RpmsInfo = provider(
    doc = "Metadata for a collection of RPMs",
    fields = {
        "lock": "The lockfile used to generate the RPMs",
        "keys": "depset of the OpenPGP public key files the RPMs are signed with",
    },
)
