"""Rules for building sysext images."""

load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("@tar.bzl//tar:tar.bzl", "tar")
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

    if "_" in ctx.attr.sysext_version or "+" in ctx.attr.sysext_version:
        # Systemd parses `name_version_arch`
        fail("`sysext_version` may not contain '_' or '+'")

    args = ctx.actions.args()
    args.add(root)
    args.add("--out", out)
    args.add("--os-release", baseinfo.os_release)
    args.add("--release", release)
    args.add("--arch", ctx.attr.arch)
    if not ctx.attr.sysext_name:
        # Bazel 9.3 has a bug - the missing attribute on the macro prints an
        # error, but then just passes an empty string to the rest of the build
        fail("`sysext_name` may not be empty")
    args.add("--name", ctx.attr.sysext_name)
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
            name = ctx.attr.sysext_name,
            version = ctx.attr.sysext_version,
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
    "sysext_name": attr.string(mandatory = True),
    "sysext_version": attr.string(),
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
        sysext_name,
        sysext_version,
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
        sysext_name = sysext_name,
        sysext_version = sysext_version,
        rpms = kwargs["rpms"],
    )

sysext = macro(
    implementation = _sysext_impl,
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
        "sysexts": attr.label_list(mandatory = True, allow_files = [".raw"], providers = [SysextInfo]),
        "prefix": attr.string(),
        "directory": attr.string(),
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
    inherit_attrs = _sysext_mtree,
    attrs = {"filename": attr.string()},
)
