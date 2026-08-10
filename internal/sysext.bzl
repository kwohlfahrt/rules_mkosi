"""Rules for building sysext images."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "dnf_lockfile", "dnf_lockfile_test", "dnf_lockfile_update")

def finish_sysext(ctx, out, *, root):
    cmd = """
        set -eu

        root=$(mktemp -d)
        tar -xf {root} -C "$root"

        rm -rf "$root"/usr/lib/sysimage/rpm
        rm -f "$root"/usr/lib/os-release

        mkdir -p "$root"/usr/lib/extension-release.d

        systemd-repart --offline=yes --no-pager \\
            --make-ddi=sysext --defer-partitions=root-verity-sig \\
            --copy-source="$root" {out}
    """.format(
        root = shell.quote(root.path),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "FinishSysext",
        outputs = [out],
        inputs = [root],
        command = cmd,
    )

def _sysext_root_impl(ctx):
    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(ctx, root, rpms = ctx.files.rpms)
    out = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    finish_sysext(ctx, out, root = root)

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
