"""Rules for building sysext images."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")

SYSTEMD_ARCH = select({
    "@platforms//cpu:x86_64": "x86-64",
    "@platforms//cpu:aarch64": "arm64",
})

def finish_sysext(ctx, out, *, name, root, arch, baseinfo):
    tc = ctx.toolchains["//toolchain:mkosi"]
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
    ctx.actions.run(
        mnemonic = "MkosiFinishSysext",
        executable = tc.sandbox,
        arguments = ["bash", "-c", cmd],
        outputs = [out],
        inputs = [root, baseinfo.os_release],
        tools = tc.files,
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
    toolchains = ["//toolchain:mkosi"],
)

def _sysext_impl(name, visibility, **kwargs):
    arch = kwargs.pop("arch", None) or SYSTEMD_ARCH
    locked_rpms(name = name + ".lock", **kwargs)

    # TODO: Test compatibility between base + overlay RPMs
    sysext_root(
        name = name,
        visibility = visibility,
        arch = arch,
        **kwargs
    )

sysext = macro(
    implementation = _sysext_impl,
    inherit_attrs = sysext_root,
)

def _bundle_sysexts_impl(ctx):
    sysexts = ctx.files.sysexts
    service = ctx.file._service
    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))

    cmd = """
        root=$(mktemp -d)

        mkdir -p "$root"/usr/share/extensions
        cp -t "$root"/usr/share/extensions {sysexts}

        mkdir -p "$root"/usr/lib/systemd/system/
        cp -t "$root"/usr/lib/systemd/system/ {service}

        sysext_wants="$root"/usr/lib/systemd/system/systemd-sysext.service.wants/
        mkdir -p "$sysext_wants"
        for sysext in "$root"/usr/share/extensions/*; do
            ln -s ../link-sysext@.service "$sysext_wants"/link-sysext@$(basename "$sysext" .raw).service
        done

        tar -cf {out} -C "$root" .
    """.format(
        sysexts = " ".join([shell.quote(s.path) for s in sysexts]),
        service = shell.quote(service.path),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "MkosiBundleSysexts",
        command = cmd,
        outputs = [out],
        inputs = sysexts + [service],
    )
    return [DefaultInfo(files = depset([out]))]

bundle_sysexts = rule(
    implementation = _bundle_sysexts_impl,
    attrs = {
        "sysexts": attr.label_list(allow_files = [".raw"]),
        "_service": attr.label(
            allow_single_file = [".service"],
            default = ":link-sysext@.service",
        ),
    },
    exec_compatible_with = ["@platforms//os:linux"],
)
