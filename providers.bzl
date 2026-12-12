"""Providers for intermediate stages."""

KernelInfo = provider(
    doc = "Kernel version metadata",
    fields = {
        "image": "The kernel image file",
        "stub": "The EFI stub file",
        "modules": "Directory containing modules for the kernel image",
        "version": "File containing the kernel's uname",
        "arch": "The kernel's target machine architecture",
    },
)

RootInfo = provider(
    doc = "Information about a filesystem root",
    fields = {
        "os_release_flags": "Bazel-level attributes injected into `os-release`, for templating outputs",
        "os_release": "The `/etc/os-release` file, for sysext compatibility",
        "modules": "The original kernel and modules, before filtering",
        "efi": "The EFI stub",
        "arch": "The root's target machine architecture",
    },
)

ImageInfo = provider(
    doc = "Assembled image info",
    fields = {
        "hashes": "File containing the partition hashes",
        "sector_size": "Disk image sector size",
        "architectures": "The image's target machine architectures",
        "os_release_flags": "Bazel-level attributes injected into `os-release`, for templating outputs",
    },
)

ExtensionRootInfo = provider(
    doc = "Information about an extension filesystem root",
    fields = {
        "os_release_flags": "The parent OS release flags",
        "os_release": "The parent `os-release` file",
        "arch": "The root's target machine architecture",
    },
)

ExtensionInfo = provider(
    doc = "Assembled extension info",
    fields = {
        "name": "The name of the extension (as in `extension-release.<name>`)",
        "version": "The version of the extension",
        "os_release_flags": "The parent OS release flags",
        "ext_type": "The type of extension (`sysext` or `confext`)",
        "ext_release_flags": "The extension version flags",
        "ext_release": "The `extension-release` file",
        "architecture": "The extension's target machine architecture",
    },
)

ExtensionBundleInfo = provider(
    doc = "Bundled extension info",
    fields = {
        "os_release_flags": "The parent OS release flags",
        "architecture": "The extension's target machine architecture",
    },
)

RpmsInfo = provider(
    doc = "Metadata for a collection of RPMs",
    fields = {
        "lock": "The lockfile used to generate the RPMs",
        "keys": "depset of the OpenPGP public key files the RPMs are signed with",
    },
)
