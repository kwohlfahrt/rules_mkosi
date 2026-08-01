"""Macro helpers for building images."""

load(":rules.bzl", "cpio_archive", "dnf_root")

def _initrd_impl(name, visibility, **kwargs):
    dnf_root(
        name = name + "_root",
        **kwargs
    )
    cpio_archive(
        name = name,
        root = ":" + name + "_root",
        visibility = visibility,
    )

initrd = macro(
    implementation = _initrd_impl,
    inherit_attrs = dnf_root,
)
