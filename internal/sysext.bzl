"""Rules for building sysext images."""

load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("//:providers.bzl", "RootInfo", "RpmsInfo", "SysextInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")

SYSTEMD_ARCH = select({
    "@platforms//cpu:x86_64": "x86-64",
    "@platforms//cpu:aarch64": "arm64",
})

def _sysext_root_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]

    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(
        ctx,
        ctx.file._install_script,
        root,
        rpms = ctx.attr.rpms[DefaultInfo].files,
        keys = ctx.attr.rpms[RpmsInfo].keys,
    )

    baseinfo = ctx.attr.baseroot[RootInfo]
    out = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    release = ctx.actions.declare_file("{name}_sysext-release".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(root)
    args.add("--out", out)
    args.add("--os-release", baseinfo.os_release)
    args.add("--release", release)
    args.add("--arch", ctx.attr.arch)
    args.add("--name", ctx.label.name)
    args.add("--modules", baseinfo.modules)
    sysext_release_flags = ctx.attr.sysext_release | {
        k: v[BuildSettingInfo].value
        for k, v in ctx.attr.sysext_release_flags.items()
    }
    for k, v in sysext_release_flags.items():
        args.add_all("--sysext-release", [k, v])
    args.add_all(ctx.files.repart_d, before_each = "--definitions", expand_directories = False)
    args.add_all(ctx.files.extras, before_each = "--extra")
    args.add_all(ctx.attr.modules, before_each = "--module")
    args.add_all(ctx.attr.firmwares, before_each = "--firmware")

    ctx.actions.run(
        mnemonic = "MkosiFinishSysext",
        executable = tc.sandbox,
        arguments = [ctx.file._sysext_script.path, args],
        outputs = [out, release],
        inputs = [
            ctx.file._sysext_script,
            ctx.file._filter_script,
            root,
            baseinfo.os_release,
            baseinfo.modules,
        ] + ctx.files.extras + ctx.files.repart_d,
        tools = tc.files,
        env = {
            "FILTER_SCRIPT": ctx.file._filter_script.path,
        },
    )
    return [
        DefaultInfo(files = depset([out])),
        SysextInfo(
            os_release_flags = baseinfo.os_release_flags,
            sysext_release_flags = sysext_release_flags,
            sysext_release = release,
        ),
    ]

_sysext_root_attrs = {
    "baseroot": attr.label(
        allow_single_file = [".tar"],
        providers = [RootInfo],
        mandatory = True,
    ),
    "modules": attr.string_list(default = []),
    "firmwares": attr.string_list(default = []),
    "extras": attr.label_list(allow_files = [".tar"]),
    "repart_d": attr.label_list(allow_files = [".d"]),
    "sysext_release": attr.string_dict(),
    "sysext_release_flags": attr.string_keyed_label_dict(providers = [BuildSettingInfo]),
}

sysext_root = rule(
    implementation = _sysext_root_impl,
    attrs = _sysext_root_attrs | {
        "arch": attr.string(),
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
        "_install_script": attr.label(
            default = ":dnf_install.sh",
            allow_single_file = [".sh"],
        ),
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

def _sysext_impl(
        name,
        visibility,
        baseroot,
        modules,
        firmwares,
        extras,
        repart_d,
        sysext_release,
        sysext_release_flags,
        **kwargs):
    locked_rpms(name = name + ".lock", baseroot = baseroot, **kwargs)

    # TODO: Test compatibility between base + overlay RPMs
    sysext_root(
        name = name,
        visibility = visibility,
        arch = SYSTEMD_ARCH,
        extras = extras,
        modules = modules,
        firmwares = firmwares,
        baseroot = baseroot,
        repart_d = repart_d,
        sysext_release = sysext_release,
        sysext_release_flags = sysext_release_flags,
        rpms = kwargs["rpms"],
    )

sysext = macro(
    implementation = _sysext_impl,
    inherit_attrs = locked_rpms,
    attrs = _sysext_root_attrs,
)

def _bundle_sysexts_impl(ctx):
    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add_all(ctx.files.sysexts)
    args.add("--extra", ctx.file._extra)
    args.add("--out", out)

    ctx.actions.run(
        mnemonic = "MkosiBundleSysexts",
        executable = ctx.file._sysext_script,
        arguments = [args],
        outputs = [out],
        inputs = [ctx.file._extra] + ctx.files.sysexts,
    )
    return [DefaultInfo(files = depset([out]))]

bundle_sysexts = rule(
    implementation = _bundle_sysexts_impl,
    attrs = {
        "sysexts": attr.label_list(allow_files = [".raw"]),
        "_extra": attr.label(
            allow_single_file = True,
            default = ":sysext-extra",
        ),
        "_sysext_script": attr.label(
            default = ":bundle_sysexts.sh",
            allow_single_file = [".sh"],
        ),
    },
    exec_compatible_with = ["@platforms//os:linux"],
)
