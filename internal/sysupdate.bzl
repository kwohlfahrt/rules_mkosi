"""Dev server to serve system updates"""

load("@bazel_lib//lib:copy_to_directory.bzl", "copy_to_directory")
load("@rules_python//python:py_binary.bzl", "py_binary")
load("@tar.bzl//tar:tar.bzl", "tar_lib")
load("//:providers.bzl", "ExtensionBundleInfo", "ExtensionInfo", "ImageInfo")
load(":misc.bzl", "wrapper")

_SERVER_SRC = Label("//internal:sysupdate.py")

def _sysupdate_server_impl(name, images, sysexts, visibility):
    partitions = name + "_partitions"
    native.filegroup(
        name = partitions,
        srcs = images,
        output_group = "partitions",
    )
    ukis = name + "_ukis"
    native.filegroup(
        name = ukis,
        srcs = images,
        output_group = "ukis",
    )

    # Use manual paths instead of ["**"] due to bazel-contrib/bazel-lib#1293
    root_paths = []
    for image in images + sysexts:
        if image.package:
            root_paths.extend([image.package, "{}/{}".format(image.package, image.name)])
        else:
            root_paths.append(image.name)
    staging = name + "_staging"
    copy_to_directory(
        name = staging,
        srcs = [":" + partitions, ":" + ukis] + sysexts,
        root_paths = root_paths,
    )

    shasums = name + "_sha256sums"
    native.genrule(
        name = shasums,
        srcs = [":" + staging],
        outs = [name + ".SHA256SUMS"],
        cmd = """
            shopt -s nullglob
            cd "$<"
            files=(./*)
            if (( $${#files[@]} )); then
                "$$OLDPWD"/$(COREUTILS_BIN) sha256sum "$${files[@]}"
            fi > "$$OLDPWD/$@"
        """,
        toolchains = ["@bazel_lib//lib:coreutils_toolchain_type"],
    )

    py_binary(name = name + "_bin", srcs = [_SERVER_SRC], main = _SERVER_SRC)

    # Bake in the internal arguments, so server can run in tests
    wrapper(
        name = name,
        binary = name + "_bin",
        arguments = ["$(rootpaths :{})".format(n) for n in [staging, shasums]],
        data = [":" + n for n in [staging, shasums]],
        visibility = visibility,
    )

sysupdate_server = macro(
    implementation = _sysupdate_server_impl,
    doc = "A simple local server to host sysupdate transfers.",
    attrs = {
        "images": attr.label_list(
            providers = [ImageInfo],
            # necessary for the root_paths workaround above
            configurable = False,
            doc = "Image files to host.",
        ),
        "sysexts": attr.label_list(
            providers = [ExtensionInfo],
            configurable = False,
            doc = "Sysext files to host.",
        ),
    },
)

_DIR = "{} uid=0 gid=0 mode=0755 time=0 type=dir"
_FILE = "{} uid=0 gid=0 mode=0644 time=0 type=file content={}"

def _sysext_mtree_impl(ctx):
    lines = ["#mtree"]

    files = {}
    directories = set([
        ctx.attr.directory.format(**s[ExtensionInfo].os_release_flags)
        for s in ctx.attr.sysexts
        if s[ExtensionInfo].os_release_flags
    ])
    if not directories:
        # Check that we have no format specifiers
        directories = [ctx.attr.directory.format()]
    if len(directories) != 1:
        fail("Expected one prefix directory for all sysexts, got {}".format(len(directories)))
    [directory] = directories
    directory = directory or "."
    parts = directory.split("/") if directory else []
    dirs = ["/".join(parts[:i + 1]) for i in range(len(parts))] + [
        "{}/confext".format(directory),
        "{}/sysext".format(directory),
    ]

    for sysext in ctx.attr.sysexts:
        info = sysext[ExtensionInfo]
        if info.version:
            filename = "{type}/{name}.raw.v/{name}_{version}.raw".format(
                type = info.ext_type,
                name = info.name,
                version = info.version,
            )
        else:
            filename = "{type}/{name}.raw".format(type = info.ext_type, name = info.name)
        filename = "{}/{}".format(directory or ".", filename)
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
            allow_empty = False,
            allow_files = [".raw"],
            providers = [ExtensionInfo],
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

def _tar_impl(ctx):
    providers = tar_lib.implementation(ctx)
    sysexts = [s[ExtensionInfo] for s in ctx.attr.srcs]
    architectures = set([s.architecture for s in sysexts]).difference([None])

    if len(architectures) > 1:
        fail("Cannot bundle extensions with multiple architectures")
    elif architectures:
        [architecture] = architectures
    else:
        architecture = None

    os_release_flags = [s.os_release_flags for s in sysexts if s.os_release_flags != None]
    if not all([flags == os_release_flags[0] for flags in os_release_flags[1:]]):
        fail("Cannot bundle extensions with different `os_release_flags`")

    return providers + [ExtensionBundleInfo(
        architecture = architecture,
        os_release_flags = os_release_flags,
    )]

_tar = rule(
    implementation = _tar_impl,
    attrs = tar_lib.attrs,
    toolchains = [tar_lib.toolchain_type, "@bazel_lib//lib:coreutils_toolchain_type"],
)

def _sysext_tar_impl(name, visibility, **kwargs):
    sysexts = kwargs["sysexts"]
    _sysext_mtree(name = name + "_mtree", **kwargs)
    _tar(
        name = name,
        srcs = sysexts,
        mtree = ":" + name + "_mtree",
        visibility = visibility,
    )

extension_tar = macro(
    implementation = _sysext_tar_impl,
    doc = "Bundle a group of extensions into an archive, for serving as an update.",
    inherit_attrs = _sysext_mtree,
)
