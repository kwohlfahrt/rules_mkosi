"""Dev server to serve system updates"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@rules_python//python:py_binary.bzl", "py_binary")
load("@tar.bzl//tar:tar.bzl", "tar_lib")
load("//:providers.bzl", "ExtensionBundleInfo", "ExtensionInfo", "ImageInfo")
load(":misc.bzl", "systemd_arch", "wrapper")

def _add_link(ctx, name, target, directory = False):
    path = paths.join(ctx.label.name, name)
    out = ctx.actions.declare_directory(path) if directory else ctx.actions.declare_file(path)
    ctx.actions.symlink(output = out, target_file = target)
    return out

def _sysupdate_bundle_impl(ctx):
    hashes = ctx.actions.declare_file(paths.join(ctx.label.name, "SHA256SUMS"))
    outputs = [hashes]

    args = ctx.actions.args()
    args.add("--out", hashes)
    inputs = []
    links = set()

    for image in ctx.attr.images:
        info = image[ImageInfo]
        [architecture] = info.architectures
        if not ctx.attr.image_filename:
            fail("`image_filename` must be provided with `images`")
        name = ctx.attr.image_filename.format(
            architecture = systemd_arch(architecture),
            **info.os_release_flags
        )

        partitions = image[OutputGroupInfo].partitions.to_list()
        if not partitions:
            fail("{image} has no partitions to serve.".format(image = image.label))
        [partitions] = image[OutputGroupInfo].partitions.to_list()
        outputs.append(_add_link(ctx, name, partitions, directory = True))
        args.add_all("--partitions", [name, partitions])
        inputs.append(partitions)
        if name in links:
            fail("Multiple images have the same name: {name}".format(name = name))
        links.add(name)

        name = name + ".efi"
        [uki] = image[OutputGroupInfo].ukis.to_list()
        outputs.append(_add_link(ctx, name, uki))
        args.add_all("--uki", [name, uki])
        inputs.append(uki)
        links.add(name)

    for ext in ctx.attr.exts:
        info = ext[ExtensionInfo]
        if not ctx.attr.ext_filename:
            fail("`ext_filename` must be provided with `exts`")
        name = ctx.attr.ext_filename.format(
            architecture = systemd_arch(info.architecture) if info.architecture != None else "any",
            name = info.name,
            version = info.version,
            **((info.os_release_flags or {}) | info.ext_release_flags)
        ) + ".raw"
        if name in links:
            fail("Multiple extensions have the same name: {name}".format(name = name))
        [extension] = ext[DefaultInfo].files.to_list()
        outputs.append(_add_link(ctx, name, extension))
        args.add_all("--extension", [name, extension])
        inputs.append(extension)
        links.add(name)

    for ext_bundle in ctx.attr.ext_bundles:
        info = ext_bundle[ExtensionBundleInfo]
        if not ctx.attr.ext_bundle_filename:
            fail("`ext_bundle_filename` must be provided with `ext_bundles`")
        name = ctx.attr.ext_bundle_filename.format(
            architecture = systemd_arch(info.architecture) if info.architecture != None else "any",
            **(info.os_release_flags or {})
        ) + ".tar"
        if name in links:
            fail("Multiple extension bundles have the same name: {name}".format(name = name))
        [bundle] = ext_bundle[DefaultInfo].files.to_list()
        outputs.append(_add_link(ctx, name, bundle))
        args.add_all("--bundle", [name, bundle])
        inputs.append(bundle)
        links.add(name)

    ctx.actions.run(
        mnemonic = "SysupdateHash",
        executable = ctx.executable._hash_script,
        arguments = [args],
        outputs = [hashes],
        inputs = inputs,
    )

    return [
        DefaultInfo(files = depset(outputs), runfiles = ctx.runfiles(files = outputs)),
        OutputGroupInfo(hashes = depset([hashes])),
    ]

sysupdate_bundle = rule(
    implementation = _sysupdate_bundle_impl,
    attrs = {
        "image_filename": attr.string(
            doc = "The name at which to serve images, formatted with `architecture` and `os-release` flags.",
        ),
        "images": attr.label_list(
            providers = [ImageInfo],
            doc = "Image files to host.",
        ),
        "ext_filename": attr.string(
            doc = "The name at which to serve extensions, formatted with `architecture`, `name`, `version`, the base image's `os-release` flags, and `extension-release` flags.",
        ),
        "exts": attr.label_list(
            providers = [ExtensionInfo],
            doc = "Sysext files to host.",
        ),
        "ext_bundle_filename": attr.string(
            doc = "The name at which to serve extension bundles, formatted with `architecture`, and the base image's `os-release` flags.",
        ),
        "ext_bundles": attr.label_list(
            providers = [ExtensionBundleInfo],
            doc = "Sysext bundle files to host.",
        ),
        "_hash_script": attr.label(
            default = ":sysupdate_hash",
            executable = True,
            cfg = "exec",
        ),
    },
)

_SERVER_SRC = Label("//internal:sysupdate.py")

def _sysupdate_server_impl(name, visibility, **kwargs):
    sysupdate_bundle(name = name + "_bundle", **kwargs)
    native.filegroup(
        name = name + "_hashes",
        srcs = [":" + name + "_bundle"],
        output_group = "hashes",
    )

    py_binary(name = name + "_bin", srcs = [_SERVER_SRC], main = _SERVER_SRC)
    wrapper(
        name = name,
        binary = name + "_bin",
        # Bake in the internal arguments, so server can run in tests
        arguments = ["$(rootpath :{name}_hashes)".format(name = name)],
        data = [":" + name + "_bundle", ":" + name + "_hashes"],
        visibility = visibility,
    )

sysupdate_server = macro(
    implementation = _sysupdate_server_impl,
    doc = "A simple local server to host sysupdate transfers.",
    inherit_attrs = sysupdate_bundle,
)

_DIR = "{} uid=0 gid=0 mode=0755 time=0 type=dir"
_FILE = "{} uid=0 gid=0 mode=0644 time=0 type=file content={}"

def _sysext_mtree_impl(ctx):
    lines = ["#mtree"]

    files = {}
    directories = set([
        ctx.attr.directory.format(**s[ExtensionInfo].os_release_flags)
        for s in ctx.attr.exts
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

    for sysext in ctx.attr.exts:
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
        "exts": attr.label_list(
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
        os_release_flags = os_release_flags[0] if os_release_flags else None,
    )]

_tar = rule(
    implementation = _tar_impl,
    attrs = tar_lib.attrs,
    toolchains = [tar_lib.toolchain_type, "@bazel_lib//lib:coreutils_toolchain_type"],
)

def _sysext_tar_impl(name, visibility, **kwargs):
    _sysext_mtree(name = name + "_mtree", **kwargs)
    _tar(
        name = name,
        srcs = kwargs["exts"],
        mtree = ":" + name + "_mtree",
        visibility = visibility,
    )

extension_tar = macro(
    implementation = _sysext_tar_impl,
    doc = "Bundle a group of extensions into an archive, for serving as an update.",
    inherit_attrs = _sysext_mtree,
)
