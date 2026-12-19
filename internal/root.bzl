"""Rules for finalizing and building an image."""

load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("//:providers.bzl", "RootInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")
load(":misc.bzl", "ArchInfo")

def _image_root_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    tar_tc = ctx.exec_groups["tar"].toolchains["@tar.bzl//tar/toolchain:type"]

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
            "@" + ctx.file.root.path,
        ],
        outputs = [modules],
        inputs = [ctx.file.root],
        tools = tar_tc.default.files,
        exec_group = "tar",
    )

    efi = ctx.actions.declare_file("{name}.efi.stub".format(name = ctx.label.name))
    ctx.actions.run(
        mnemonic = "MkosiExtractEfi",
        executable = tar_tc.tarinfo.binary,
        arguments = [
            "-xf",
            ctx.file.root.path,
            "-C",
            efi.dirname,
            "-s",
            "|.*|{name}.efi.stub|".format(name = ctx.label.name),
            "--include=./usr/lib/systemd/boot/efi/linux*.efi.stub",
        ],
        outputs = [efi],
        inputs = [ctx.file.root],
        tools = tar_tc.default.files,
        exec_group = "tar",
    )

    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))
    release = ctx.actions.declare_file("{name}_os-release".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(ctx.file.root)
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
        inputs = [ctx.file.root, ctx.file._finish_script, ctx.file._filter_script] + ctx.files.extras,
        tools = tc.files,
        execution_requirements = tc.execution_requirements,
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
            arch = ctx.attr._arch[ArchInfo].name,
        ),
    ]

MODULE_FILTERS = {
    "modules": attr.string_list(default = ["*"], doc = "Kernel modules to keep (supports globs)."),
    "firmwares": attr.string_list(default = [], doc = "Firmware files to keep (supports globs)."),
}

_image_root_attrs = {
    "extras": attr.label_list(
        allow_files = [".tar"],
        doc = "Extra archives to unpack on top of the installed packages. All files will be owned by `root:root`.",
    ),
    "os_release": attr.string_dict(doc = "Values to include in `/etc/os-release`."),
    "os_release_flags": attr.string_keyed_label_dict(
        providers = [BuildSettingInfo],
        doc = "Values to include in `/etc/os-release` (Bazel flags).",
    ),
} | MODULE_FILTERS

_image_root = rule(
    implementation = _image_root_impl,
    attrs = _image_root_attrs | {
        "root": attr.label(allow_single_file = [".tar"], mandatory = True),
        "_finish_script": attr.label(default = ":finish_root.sh", allow_single_file = [".sh"]),
        "_filter_script": attr.label(default = ":filter_modules.sh", allow_single_file = [".sh"]),
        "_arch": attr.label(default = "//internal:arch", providers = [ArchInfo]),
    },
    toolchains = ["//toolchain:mkosi", "@tar.bzl//tar/toolchain:type"],
    exec_groups = {
        "tar": exec_group(toolchains = ["@tar.bzl//tar/toolchain:type"]),
    },
)

def _root_impl(name, visibility, extras, modules, firmwares, os_release, os_release_flags, **kwargs):
    locked_rpms(name = name + ".lock", **kwargs)
    dnf_install(name = name + "_root", rpms = kwargs["rpms"])
    _image_root(
        name = name,
        root = ":" + name + "_root",
        extras = extras,
        modules = modules,
        firmwares = firmwares,
        os_release = os_release,
        os_release_flags = os_release_flags,
        visibility = visibility,
    )

root = macro(
    implementation = _root_impl,
    doc = "Build a root filesystem with a set of installed packages.",
    inherit_attrs = locked_rpms,
    attrs = {"baseroot": None} | _image_root_attrs,
)
