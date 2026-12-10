"""Rules for building sysext images."""

load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("@tar.bzl//tar:tar.bzl", "tar")
load("//:providers.bzl", "RootInfo", "RpmsInfo", "SysextInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")
load(":misc.bzl", "SYSTEMD_ARCH", "SYSTEMD_ARCHITECTURES")
load(":root.bzl", "MODULE_FILTERS")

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

    baseinfo = ctx.attr.baseroot[RootInfo] if ctx.attr.baseroot else None
    sysext_release_flags = ctx.attr.sysext_release | {
        k: v[BuildSettingInfo].value
        for k, v in ctx.attr.sysext_release_flags.items()
    }
    sysext_name = ctx.attr.sysext_name
    if ctx.attr.sysext_name_flag:
        if sysext_name:
            fail("`sysext_name` and `sysext_name_flag` may not both be set")
        sysext_name = ctx.attr.sysext_name_flag[BuildSettingInfo].value
    if not sysext_name:
        # Bazel 9.3 has a bug - the missing attribute on the macro prints an
        # error, but then just passes an empty string to the rest of the build
        fail("`sysext_name` may not be empty")

    sysext_version = ctx.attr.sysext_version
    if ctx.attr.sysext_version_flag:
        if sysext_version:
            fail("`sysext_version` and `sysext_version_flag` may not both be set")
        sysext_version = ctx.attr.sysext_version_flag[BuildSettingInfo].value
    if "_" in sysext_version or "+" in sysext_version:
        # Systemd parses `name_version_arch`
        fail("`sysext_version` may not contain '_' or '+'")

    os_release_flags = baseinfo.os_release_flags if baseinfo else {}
    if ctx.attr.filename:
        filename = ctx.attr.filename.format(
            name = sysext_name,
            version = sysext_version,
            **(os_release_flags | sysext_release_flags)
        )
    else:
        filename = ctx.label.name + ".raw"
    out = ctx.actions.declare_file(filename)
    release = ctx.actions.declare_file("{name}_sysext-release".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(root)
    inputs = [ctx.file._sysext_script, ctx.file._filter_script, root] + ctx.files.extras + ctx.files.repart_d

    args.add("--out", out)
    if baseinfo:
        args.add("--os-release", baseinfo.os_release)
        inputs.append(baseinfo.os_release)
        args.add("--extra", baseinfo.modules)
        inputs.append(baseinfo.modules)
    args.add("--release", release)
    args.add("--arch", ctx.attr.arch)
    args.add("--seed", ctx.attr.seed)
    args.add("--name", sysext_name)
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
        inputs = inputs,
        tools = tc.files,
        env = {
            "FILTER_SCRIPT": ctx.file._filter_script.path,
        },
    )
    return [
        DefaultInfo(files = depset([out])),
        SysextInfo(
            name = sysext_name,
            version = sysext_version,
            os_release_flags = os_release_flags,
            sysext_release_flags = sysext_release_flags,
            sysext_release = release,
        ),
    ]

_sysext_root_attrs = {
    "baseroot": attr.label(
        allow_single_file = [".tar"],
        providers = [RootInfo],
        doc = "The base filesystem, only new packages will be bundled in the sysest.",
    ),
    "extras": attr.label_list(
        allow_files = [".tar"],
        doc = "Extra archives to unpack on top of the installed packages.",
    ),
    "repart_d": attr.label_list(
        allow_files = [".d"],
        doc = "Additional repart definitions to include.",
    ),
    "seed": attr.string(default = "random", doc = "Seed, as passed to `systemd-repart --seed`"),
    "ext_type": attr.string(values = ["sysext", "confext"], default = "sysext"),
    "sysext_name": attr.string(
        mandatory = True,
        doc = "The sysext name, as in `extension-release.<name>`.",
    ),
    "sysext_name_flag": attr.label(
        providers = [BuildSettingInfo],
        doc = "The sysext name, as in `extension-release.<name>` (Bazel flag).",
    ),
    "sysext_version": attr.string(doc = "The sysext version, may not contain `+` or `_`."),
    "sysext_version_flag": attr.label(providers = [BuildSettingInfo], doc = "The sysext version (Bazel flag)."),
    "sysext_release": attr.string_dict(doc = "Values to include in `extension-release`."),
    "sysext_release_flags": attr.string_keyed_label_dict(
        providers = [BuildSettingInfo],
        doc = "Values to include in `extension-release` (Bazel flags).",
    ),
    "filename": attr.string(
        doc = "The output filename, formatted with `name`, `version`, `extension-release` flags, and the base's `os-release` flags",
    ),
} | MODULE_FILTERS

sysext_root = rule(
    implementation = _sysext_root_impl,
    attrs = _sysext_root_attrs | {
        "arch": attr.string(values = SYSTEMD_ARCHITECTURES.values(), mandatory = True),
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
        seed,
        ext_type,
        sysext_release,
        sysext_release_flags,
        sysext_name,
        sysext_name_flag,
        sysext_version,
        sysext_version_flag,
        filename,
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
        seed = seed,
        ext_type = ext_type,
        sysext_release = sysext_release,
        sysext_release_flags = sysext_release_flags,
        sysext_name = sysext_name,
        sysext_name_flag = sysext_name_flag,
        sysext_version = sysext_version,
        sysext_version_flag = sysext_version_flag,
        rpms = kwargs["rpms"],
        filename = filename,
    )

sysext = macro(
    implementation = _sysext_impl,
    doc = "Build a sysext.",
    inherit_attrs = locked_rpms,
    attrs = _sysext_root_attrs,
)

_DIR = "{} uid=0 gid=0 mode=0755 time=0 type=dir"
_FILE = "{} uid=0 gid=0 mode=0644 time=0 type=file content={}"

def _sysext_mtree_impl(ctx):
    lines = ["#mtree"]

    files = {}
    directories = set([
        ctx.attr.directory.format(**s[SysextInfo].os_release_flags)
        for s in ctx.attr.sysexts
    ])
    if len(directories) != 1:
        fail("Expected one prefix directory for all sysexts, got {}".format(len(directories)))
    [directory] = directories
    parts = directory.split("/") if directory else []
    dirs = ["/".join(parts[:i + 1]) for i in range(len(parts))]

    for sysext in ctx.attr.sysexts:
        info = sysext[SysextInfo]
        if info.version:
            filename = "{name}.raw.v/{name}_{version}.raw".format(name = info.name, version = info.version)
        else:
            filename = "{name}.raw".format(name = info.name)
        if directory:
            filename = "{}/{}".format(directory, filename)
        for file in sysext[DefaultInfo].files.to_list():
            files[file.path] = filename

    if ctx.attr.prefix:
        files = {src: "{}/{}".format(ctx.attr.prefix, dest) for src, dest in files.items()}
        dirs = ["{}/{}".format(ctx.attr.prefix, d) for d in dirs]

    lines.extend([_DIR.format(d) for d in dirs])  # Define dirs for reproducibility
    lines.extend([_FILE.format(dest, src) for src, dest in files.items()])

    out = ctx.actions.declare_file(ctx.label.name + ".mtree")
    ctx.actions.write(out, "\n".join(lines) + "\n")
    return [DefaultInfo(files = depset([out]))]

_sysext_mtree = rule(
    implementation = _sysext_mtree_impl,
    attrs = {
        "sysexts": attr.label_list(
            mandatory = True,
            allow_files = [".raw"],
            providers = [SysextInfo],
            doc = "Sysexts to bundle, must all be built from the same base",
        ),
        "prefix": attr.string(
            doc = "Prefix to add to all paths, but not create in the archive",
        ),
        "directory": attr.string(
            doc = "Directory in which to save the sysexts. Formatted with the sysexts' `os-release` flags.",
        ),
    },
)

def _named_tar_impl(ctx):
    if ctx.attr.filename:
        filenames = set([
            ctx.attr.filename.format(**s[SysextInfo].os_release_flags)
            for s in ctx.attr.sysexts
        ])
        if len(filenames) != 1:
            fail("Expected one formatted filename for all sysexts, got {}".format(len(filenames)))
        [filename] = filenames
    else:
        filename = ctx.label.name + ".tar"
    out = ctx.actions.declare_file(filename)
    ctx.actions.symlink(output = out, target_file = ctx.file.src)
    return [DefaultInfo(files = depset([out]))]

_named_tar = rule(
    implementation = _named_tar_impl,
    attrs = {
        "src": attr.label(allow_single_file = [".tar"], mandatory = True),
        "sysexts": attr.label_list(providers = [SysextInfo], mandatory = True),
        "filename": attr.string(),
    },
)

def _sysext_tar_impl(name, visibility, filename, **kwargs):
    sysexts = kwargs["sysexts"]
    _sysext_mtree(name = name + "_mtree", **kwargs)
    tar(name = name + "_tar", srcs = sysexts, mtree = ":" + name + "_mtree")

    # To name the sysext correctly for serving with sysupdate
    _named_tar(
        name = name,
        filename = filename,
        src = name + "_tar",
        sysexts = sysexts,
        visibility = visibility,
    )

sysext_tar = macro(
    implementation = _sysext_tar_impl,
    doc = "Bundle a group of sysexts into an archive, for serving as an update.",
    inherit_attrs = _sysext_mtree,
    attrs = {"filename": attr.string()},
)
