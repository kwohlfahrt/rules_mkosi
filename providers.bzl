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

DnfLockInfo = provider(
    doc = "Lockfiles for DNF packages",
    fields = {
        "lock": "The DNF manifest",
        "meta": "The inputs used to generate the manifest",
    },
)

DnfRootInfo = provider(
    doc = "Installed package root metadata",
    fields = {
        "root": "The root .tar archive",
        "release": "The OS release version",
    },
)
