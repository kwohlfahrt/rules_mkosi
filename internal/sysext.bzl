"""Rules for building sysext images."""

load(":dnf.bzl", "dnf_lockfile", "dnf_lockfile_update")

def _sysext_root_impl(ctx):
    pass

sysext_root = rule(
    implementation = _sysext_root_impl,
    attrs = {
        "baseroot": attr.label(allow_single_file = [".tar"], mandatory = True),
        "pkgs": attr.string_list(),
        "rpms": attr.label(allow_files = [".rpm"]),
    },
)

def _sysext_impl(name, visibility, **kwargs):
    tags = kwargs.pop("tags", None) or []
    rpms = kwargs.pop("rpms")
    dnf_lockfile(
        name = name + ".lock",
        tags = tags + ["manual"],
        **kwargs
    )
    dnf_lockfile_update(
        name = name + ".lock.update",
        visibility = visibility,
        lock = ":" + name + ".lock",
        out = name + ".lock.json",
        tags = tags + ["manual"],
    )
    sysext_root(
        name = name,
        visibility = visibility,
        tags = tags,
        rpms = rpms,
        **kwargs
    )

sysext = macro(
    implementation = _sysext_impl,
    inherit_attrs = sysext_root,
)
