"""Rules for building sysext images."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("@bazel_skylib//rules:diff_test.bzl", "diff_test")
load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "dnf_lockfile", "dnf_lockfile_update", "rpms_lockfile")

SYSTEMD_ARCH = select({
    "@platforms//cpu:x86_64": "x86-64",
    "@platforms//cpu:aarch64": "arm64",
})

def finish_sysext(ctx, out, *, name, root, arch, baseinfo):
    cmd = """
        set -eu

        root=$(mktemp -d)
        tar -xf {root} -C "$root" ./usr

        rm -rf "$root"/usr/lib/sysimage/rpm
        rm -f "$root"/usr/lib/os-release

        ext_release="$root"/usr/lib/extension-release.d/extension-release.{name}
        mkdir -p $(dirname "$ext_release")
        echo ARCHITECTURE={arch} >> "$ext_release"
        (
            . {base_os_release}
            echo ID=$ID
            echo VERSION_ID=$VERSION_ID
        ) >> "$ext_release"

        systemd-repart --offline=yes --no-pager \\
            --make-ddi=sysext --exclude-partitions=root-verity-sig \\
            --copy-source="$root" {out}
    """.format(
        root = shell.quote(root.path),
        out = shell.quote(out.path),
        base_os_release = shell.quote(baseinfo.os_release.path),
        arch = arch,
        name = name,
    )
    ctx.actions.run_shell(
        mnemonic = "FinishSysext",
        outputs = [out],
        inputs = [root, baseinfo.os_release],
        command = cmd,
    )

def _sysext_root_impl(ctx):
    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(ctx, root, rpms = ctx.files.rpms)
    baseinfo = ctx.attr.baseroot[RootInfo]
    out = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    finish_sysext(
        ctx,
        out,
        name = ctx.label.name,
        root = root,
        arch = ctx.attr.arch,
        baseinfo = baseinfo,
    )

    return [DefaultInfo(files = depset([out]))]

sysext_root = rule(
    implementation = _sysext_root_impl,
    attrs = {
        "baseroot": attr.label(providers = [RootInfo]),
        "pkgs": attr.string_list(),
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
        "arch": attr.string(),
    },
    exec_compatible_with = ["//:dnf"],
)

def _sysext_impl(name, visibility, **kwargs):
    tags = kwargs.pop("tags", None) or []
    rpms = kwargs.pop("rpms")
    arch = kwargs.pop("arch", None) or SYSTEMD_ARCH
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
    rpms_lockfile(
        name = name + "-rpms.lock",
        visibility = visibility,
        rpms = rpms,
        tags = tags,
    )
    diff_test(
        name = name + ".lock.test",
        file1 = ":" + name + "-rpms.lock",
        file2 = ":" + name + ".lock",
        failure_message = "Lockfile content has drifted!",
        tags = tags + ["local"],
    )
    sysext_root(
        name = name,
        visibility = visibility,
        tags = tags,
        rpms = rpms,
        arch = arch,
        **kwargs
    )

sysext = macro(
    implementation = _sysext_impl,
    inherit_attrs = sysext_root,
)
