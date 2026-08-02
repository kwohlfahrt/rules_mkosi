"""Macro helpers for building images."""

load(":rules.bzl", "cpio_archive", "dnf_root", "kernel", "ukify")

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

def _uki_impl(name, visibility, root, initrds):
    kernel(
        name = name + "_kernel",
        root = root,
    )
    ukify(
        name = name,
        kernel = ":" + name + "_kernel",
        initrds = initrds,
        visibility = visibility,
    )

uki = macro(
    implementation = _uki_impl,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
        "initrds": attr.label_list(allow_files = [".img"]),
    },
)
