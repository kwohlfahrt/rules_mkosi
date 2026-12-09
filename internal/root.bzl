"""Rules for finalizing and building an image."""

load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")

def _dnf_root_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    tar_tc = ctx.exec_groups["tar"].toolchains["@tar.bzl//tar/toolchain:type"]

    # Produce a tar file, because Bazel doesn't tolerate dangling symlinks in a directory
    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(
        ctx,
        ctx.file._install_script,
        root,
        rpms = ctx.attr.rpms[DefaultInfo].files,
        keys = ctx.attr.rpms[RpmsInfo].keys,
    )

    modules = ctx.actions.declare_file("{name}_modules.tar".format(name = ctx.label.name))
    ctx.actions.run(
        mnemonic = "MkosiExtractModules",
        executable = tar_tc.tarinfo.binary,
        arguments = [
            "-cf",
            modules.path,
            "--exclude=./usr/lib/modules/*/dtb",
            "--include=./usr/lib/modules/*",
            "--include=./usr/lib/firmware/*",
            "@" + root.path,
        ],
        outputs = [modules],
        inputs = [root],
        tools = tar_tc.default.files,
        exec_group = "tar",
    )

    efi = ctx.actions.declare_file("{name}.efi.stub".format(name = ctx.label.name))
    ctx.actions.run(
        mnemonic = "MkosiExtractEfi",
        executable = tar_tc.tarinfo.binary,
        arguments = [
            "-xf",
            root.path,
            "-C",
            efi.dirname,
            "-s",
            "|.*|{name}.efi.stub|".format(name = ctx.label.name),
            "--include=./usr/lib/systemd/boot/efi/linux*.efi.stub",
        ],
        outputs = [efi],
        inputs = [root],
        tools = tar_tc.default.files,
        exec_group = "tar",
    )

    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))
    release = ctx.actions.declare_file("{name}_os-release".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(root)
    args.add("--out", out)
    args.add("--release", release)
    os_release_flags = ctx.attr.os_release | {
        k: v[BuildSettingInfo].value
        for k, v in ctx.attr.os_release_flags.items()
    }
    for k, v in os_release_flags.items():
        args.add_all("--os-release", [k, v])
    args.add_all(ctx.attr.modules, before_each = "--module")
    args.add_all(ctx.attr.firmwares, before_each = "--firmware")
    args.add_all(ctx.files.extras, before_each = "--extra")

    ctx.actions.run(
        mnemonic = "MkosiFinishRoot",
        executable = tc.sandbox,
        arguments = [ctx.file._finish_script.path, args],
        outputs = [out, release],
        inputs = [root, ctx.file._finish_script, ctx.file._filter_script] + ctx.files.extras,
        tools = tc.files,
        env = {
            "FILTER_SCRIPT": ctx.file._filter_script.path,
        },
    )

    return [
        DefaultInfo(files = depset([out])),
        RootInfo(
            os_release_flags = os_release_flags,
            os_release = release,
            modules = modules,
            efi = efi,
        ),
    ]

MODULE_FILTERS = {
    "modules": attr.string_list(default = ["*"], doc = "Kernel modules to keep (supports globs)."),
    "firmwares": attr.string_list(default = ["*"], doc = "Firmware files to keep (supports globs)."),
}

dnf_root_attrs = {
    "extras": attr.label_list(
        allow_files = [".tar"],
        doc = "Extra archives to unpack on top of the installed packages.",
    ),
    "os_release": attr.string_dict(doc = "Values to include in `/etc/os-release`."),
    "os_release_flags": attr.string_keyed_label_dict(
        providers = [BuildSettingInfo],
        doc = "Values to include in `/etc/os-release` (Bazel flags).",
    ),
} | MODULE_FILTERS

dnf_root = rule(
    implementation = _dnf_root_impl,
    attrs = dnf_root_attrs | {
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo], mandatory = True),
        "_install_script": attr.label(
            default = ":dnf_install.sh",
            allow_single_file = [".sh"],
        ),
        "_finish_script": attr.label(
            default = ":finish_root.sh",
            allow_single_file = [".sh"],
        ),
        "_filter_script": attr.label(
            default = ":filter_modules.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi", "@tar.bzl//tar/toolchain:type"],
    exec_groups = {
        "tar": exec_group(toolchains = ["@tar.bzl//tar/toolchain:type"]),
    },
)

def _root_impl(name, visibility, extras, modules, firmwares, os_release, os_release_flags, **kwargs):
    locked_rpms(name = name + ".lock", **kwargs)
    dnf_root(
        name = name,
        visibility = visibility,
        extras = extras,
        modules = modules,
        firmwares = firmwares,
        os_release = os_release,
        os_release_flags = os_release_flags,
        rpms = kwargs["rpms"],
    )

root = macro(
    implementation = _root_impl,
    doc = "Build a root filesystem with a set of installed packages.",
    inherit_attrs = locked_rpms,
    attrs = {"baseroot": None} | dnf_root_attrs,
)
