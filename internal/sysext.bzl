"""Rules for building sysext images."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")

SYSTEMD_ARCH = select({
    "@platforms//cpu:x86_64": "x86-64",
    "@platforms//cpu:aarch64": "arm64",
})

def _sysext_root_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]

    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(ctx, root, rpms = ctx.files.rpms)

    baseinfo = ctx.attr.baseroot[RootInfo]
    out = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(root)
    args.add("--out", out)
    args.add("--os-release", baseinfo.os_release)
    args.add("--arch", ctx.attr.arch)
    args.add("--name", ctx.label.name)
    args.add("--modules", baseinfo.modules)
    args.add_all(ctx.files.extras, before_each = "--extra")
    args.add_all(ctx.attr.modules, before_each = "--module")
    args.add_all(ctx.attr.firmwares, before_each = "--firmware")

    ctx.actions.run(
        mnemonic = "MkosiFinishSysext",
        executable = tc.sandbox,
        arguments = [ctx.file._sysext_script.path, args],
        outputs = [out],
        inputs = [
            ctx.file._sysext_script,
            ctx.file._filter_script,
            root,
            baseinfo.os_release,
            baseinfo.modules,
        ] + ctx.files.extras,
        tools = tc.files,
        env = {
            "FILTER_SCRIPT": ctx.file._filter_script.path,
        },
    )
    return [DefaultInfo(files = depset([out]))]

sysext_root = rule(
    implementation = _sysext_root_impl,
    attrs = {
        "baseroot": attr.label(providers = [RootInfo]),
        "modules": attr.string_list(default = []),
        "firmwares": attr.string_list(default = []),
        "extras": attr.label_list(allow_files = [".tar"]),
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
        "arch": attr.string(),
        "_sysext_script": attr.label(
            default = ":finish_sysext.sh",
            allow_single_file = [".sh"],
        ),
        "_filter_script": attr.label(
            default = ":filter_modules.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _sysext_impl(name, visibility, pkgs, **kwargs):
    arch = kwargs.pop("arch", None) or SYSTEMD_ARCH
    modules = kwargs.pop("modules", [])
    firmwares = kwargs.pop("firmwares", [])
    extras = kwargs.pop("extras", [])

    locked_rpms(name = name + ".lock", pkgs = pkgs, **kwargs)

    # TODO: Test compatibility between base + overlay RPMs
    sysext_root(
        name = name,
        visibility = visibility,
        arch = arch,
        extras = extras,
        modules = modules,
        firmwares = firmwares,
        **kwargs
    )

sysext = macro(
    implementation = _sysext_impl,
    inherit_attrs = sysext_root,
    attrs = {
        "pkgs": attr.string_list(),
    },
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
