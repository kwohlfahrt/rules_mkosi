"""Rules for building sysext images."""

load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("//:providers.bzl", "ExtensionInfo", "ExtensionRootInfo", "RootInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")
load(":misc.bzl", "ArchInfo", "systemd_arch")
load(":root.bzl", "MODULE_FILTERS")

def _root_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]

    baseinfo = ctx.attr.baseroot[RootInfo] if ctx.attr.baseroot else None
    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))
    arch = ctx.attr._arch[ArchInfo].name
    if baseinfo != None and baseinfo.arch != arch:
        fail("`baseroot` does not match the configured architecture")

    args = ctx.actions.args()
    inputs = [ctx.file._sysext_script, ctx.file._filter_script] + ctx.files.extras
    if ctx.file.root:
        args.add(ctx.file.root)
        inputs.append(ctx.file.root)

    args.add("--out", out)
    if baseinfo:
        args.add("--extra", baseinfo.modules)
        inputs.append(baseinfo.modules)
    args.add_all(ctx.files.extras, before_each = "--extra")
    args.add_all(ctx.attr.modules, before_each = "--module")
    args.add_all(ctx.attr.firmwares, before_each = "--firmware")

    ctx.actions.run(
        mnemonic = "MkosiFinishSysext",
        executable = tc.sandbox,
        arguments = [ctx.file._sysext_script.path, args],
        outputs = [out],
        inputs = inputs,
        tools = tc.files,
        env = {
            "FILTER_SCRIPT": ctx.file._filter_script.path,
        },
    )
    return [
        DefaultInfo(files = depset([out])),
        ExtensionRootInfo(
            os_release_flags = baseinfo.os_release_flags if baseinfo else None,
            os_release = baseinfo.os_release if baseinfo else None,
            arch = arch,
        ),
    ]

_root_attrs = {
    "baseroot": attr.label(
        allow_single_file = [".tar"],
        providers = [RootInfo],
        doc = "The base filesystem, only new packages will be bundled in the sysest.",
    ),
    "extras": attr.label_list(
        allow_files = [".tar"],
        doc = "Extra archives to unpack on top of the installed packages.",
    ),
} | MODULE_FILTERS

_root = rule(
    implementation = _root_impl,
    attrs = _root_attrs | {
        "root": attr.label(allow_single_file = [".tar"]),
        "_arch": attr.label(default = "//internal:arch", providers = [ArchInfo]),
        "_sysext_script": attr.label(default = ":finish_sysext.sh", allow_single_file = [".sh"]),
        "_filter_script": attr.label(default = ":filter_modules.sh", allow_single_file = [".sh"]),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _sysext_root_impl(
        name,
        visibility,
        baseroot,
        modules,
        firmwares,
        extras,
        **kwargs):
    locked_rpms(name = name + ".lock", baseroot = baseroot, **kwargs)
    dnf_install(name = name + "_root", rpms = kwargs["rpms"])
    _root(
        name = name,
        root = ":" + name + "_root",
        visibility = visibility,
        extras = extras,
        modules = modules,
        firmwares = firmwares,
        baseroot = baseroot,
    )

extension_root = macro(
    implementation = _sysext_root_impl,
    doc = "Build an extension root filesystem.",
    inherit_attrs = locked_rpms,
    attrs = _root_attrs,
)

def _sysext_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    root_info = ctx.attr.root[ExtensionRootInfo] if ExtensionRootInfo in ctx.attr.root else None
    arch = root_info.arch if root_info != None else ctx.attr._arch[ArchInfo].name
    if ctx.attr.noarch:
        arch = None
    sysext_release_flags = ctx.attr.ext_release | {
        k: v[BuildSettingInfo].value
        for k, v in ctx.attr.ext_release_flags.items()
    }
    sysext_name = ctx.attr.ext_name
    if ctx.attr.ext_name_flag:
        if sysext_name:
            fail("`ext_name` and `ext_name_flag` may not both be set")
        sysext_name = ctx.attr.ext_name_flag[BuildSettingInfo].value
    if not sysext_name:
        # Bazel 9.3 has a bug - the missing attribute on the macro prints an
        # error, but then just passes an empty string to the rest of the build
        fail("`ext_name` may not be empty")

    sysext_version = ctx.attr.ext_version
    if ctx.attr.ext_version_flag:
        if sysext_version:
            fail("`ext_version` and `ext_version_flag` may not both be set")
        sysext_version = ctx.attr.ext_version_flag[BuildSettingInfo].value
    if "_" in sysext_version or "+" in sysext_version:
        # Systemd parses `name_version_arch`
        fail("`ext_version` may not contain '_' or '+'")

    os_release_flags = root_info.os_release_flags if root_info != None else None
    if ctx.attr.filename:
        filename = ctx.attr.filename.format(
            name = sysext_name,
            version = sysext_version,
            **((os_release_flags or {}) | sysext_release_flags)
        )
    else:
        filename = ctx.label.name + ".raw"
    out = ctx.actions.declare_file(filename)
    release = ctx.actions.declare_file("{name}_sysext-release".format(name = ctx.label.name))

    args = ctx.actions.args()
    inputs = [ctx.file._repart_script, ctx.file.root] + ctx.files.repart_d
    for k, v in sysext_release_flags.items():
        args.add_all("--sysext-release", [k, v])
    if "ARCHITECTURE" not in sysext_release_flags:
        args.add_all("--sysext-release", ["ARCHITECTURE", systemd_arch(arch) if arch != None else "_any"])
    args.add("--seed", ctx.attr.seed)

    # Pick an arbitrary arch for `noarch` images, so the partition IDs don't
    # depend on the build host
    args.add("--arch", systemd_arch(arch or "x86_64"))
    args.add("--name", sysext_name)
    if root_info != None and root_info.os_release:
        args.add("--os-release", root_info.os_release)
        inputs.append(root_info.os_release)
    args.add_all(ctx.files.repart_d, before_each = "--definitions", expand_directories = False)
    args.add("--out", out)
    args.add("--release", release)
    args.add("--ext-type", ctx.attr.ext_type)
    args.add(ctx.file.root)

    ctx.actions.run(
        mnemonic = "MkosiRepartSysext",
        executable = tc.sandbox,
        arguments = [ctx.file._repart_script.path, args],
        outputs = [out, release],
        inputs = inputs,
        tools = tc.files,
    )

    return [
        DefaultInfo(files = depset([out])),
        ExtensionInfo(
            name = sysext_name,
            version = sysext_version,
            os_release_flags = os_release_flags,
            ext_type = ctx.attr.ext_type,
            ext_release_flags = sysext_release_flags,
            ext_release = release,
            architecture = arch,
        ),
    ]

extension = rule(
    implementation = _sysext_impl,
    doc = "Assemble an extension image.",
    attrs = {
        "root": attr.label(allow_single_file = [".tar"], mandatory = True),
        "ext_type": attr.string(
            values = ["sysext", "confext"],
            default = "sysext",
            doc = "The type of extension to build.",
        ),
        "ext_name": attr.string(
            mandatory = True,
            doc = "The extension name, as in `extension-release.<name>`.",
        ),
        "ext_name_flag": attr.label(
            providers = [BuildSettingInfo],
            doc = "The extension name, as in `extension-release.<name>` (Bazel flag).",
        ),
        "ext_version": attr.string(doc = "The extension version, may not contain `+` or `_`."),
        "ext_version_flag": attr.label(providers = [BuildSettingInfo], doc = "The extension version (Bazel flag)."),
        "ext_release": attr.string_dict(doc = "Values to include in `extension-release`."),
        "ext_release_flags": attr.string_keyed_label_dict(
            providers = [BuildSettingInfo],
            doc = "Values to include in `extension-release` (Bazel flags).",
        ),
        "repart_d": attr.label_list(
            allow_files = [".d"],
            doc = "Additional repart definitions to include.",
        ),
        "seed": attr.string(default = "random", doc = "Seed, as passed to `systemd-repart --seed`"),
        "filename": attr.string(
            doc = "The output filename, formatted with `name`, `version`, `extension-release` flags, and the base's `os-release` flags",
        ),
        "noarch": attr.bool(default = False, doc = "The image is architecture-independent."),
        "_arch": attr.label(default = "//internal:arch", providers = [ArchInfo]),
        "_repart_script": attr.label(default = ":repart_sysext.sh", allow_single_file = [".sh"]),
    },
    toolchains = ["//toolchain:mkosi"],
)
