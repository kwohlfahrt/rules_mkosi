"""Rules for building sysext images."""

load("//:providers.bzl", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "dnf_lockfile", "dnf_lockfile_test", "dnf_lockfile_update")

def _sysext_root_impl(ctx):
    out = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(ctx, out, rpms = ctx.files.rpms)
    return [DefaultInfo(files = depset([out]))]

sysext_root = rule(
    implementation = _sysext_root_impl,
    attrs = {
        "baseroot": attr.label(allow_single_file = [".tar"]),
        "pkgs": attr.string_list(),
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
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

    # TODO: Test compatibility between base + overlay RPMs
    dnf_lockfile_test(
        name = name + ".lock.test",
        visibility = visibility,
        size = "small",
        lock = ":" + name + ".lock",
        rpms = rpms,
        exec_properties = {
            "container-image": "docker://rules_mkosi:latest",
        },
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
