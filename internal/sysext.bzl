"""Rules for building sysext images."""

load("//:providers.bzl", "DnfLockInfo", "DnfRootInfo")
load(":dnf.bzl", "dnf_install", "dnf_lockfile", "dnf_lockfile_update")

def _sysext_root_impl(ctx):
    dnfroot = ctx.attr.baseroot[DnfRootInfo]
    out = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(
        ctx,
        out,
        pkgs = ctx.attr.pkgs,
        rpms = ctx.files.rpms,
        lock = ctx.attr.rpms[DnfLockInfo],
        release = dnfroot.release,
        config = ctx.file._dnf_conf,
        baseroot = ctx.attr.baseroot[DnfRootInfo],
    )
    return [DefaultInfo(files = depset([out]))]

sysext_root = rule(
    implementation = _sysext_root_impl,
    attrs = {
        "baseroot": attr.label(allow_single_file = [".tar"], mandatory = True),
        "pkgs": attr.string_list(),
        "rpms": attr.label(allow_files = [".rpm"], providers = [DnfLockInfo]),
        "_dnf_conf": attr.label(
            default = "dnf/dnf.conf",
            allow_single_file = True,
        ),
    },
    exec_compatible_with = ["//:dnf"],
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
        dst = name + ".lock.json",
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
