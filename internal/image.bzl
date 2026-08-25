"""Rules for assembling image files"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@tar.bzl//tar:mtree.bzl", "mutate")
load("@tar.bzl//tar:tar.bzl", "tar")
load("//:providers.bzl", "ImageInfo")
load(":sysext.bzl", "bundle_sysexts")
load(":uki.bzl", "uki")

def _partitions_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]

    img = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    hashes = ctx.actions.declare_file("{name}_hashes.json".format(name = ctx.label.name))
    partitions = ctx.actions.declare_directory(ctx.label.name)

    inputs = [ctx.file.root] + ctx.files.repart_d + ctx.files.extras
    args = ctx.actions.args()
    args.add(ctx.file.root)
    args.add("--out", img)
    args.add("--hashes", hashes)
    args.add("--partitions", partitions.path)

    if ctx.file.base != None:
        args.add("--base", ctx.file.base)
        inputs.append(ctx.file.base)
    args.add_all(ctx.files.extras, before_each = "--extra")
    args.add_all([d.path for d in ctx.files.repart_d], before_each = "--definitions")
    args.add("--sector-size", ctx.attr.sector_size)

    ctx.actions.run(
        mnemonic = "MkosiRepart",
        executable = tc.sandbox,
        arguments = [ctx.file._repart_script.path, args],
        outputs = [img, hashes, partitions],
        inputs = [ctx.file._repart_script] + inputs,
        tools = tc.files,
    )
    return [
        DefaultInfo(files = depset([img])),
        OutputGroupInfo(partitions = depset([partitions])),
        ImageInfo(
            hashes = hashes,
            partitions = partitions,
            sector_size = ctx.attr.sector_size,
        ),
    ]

partitions = rule(
    implementation = _partitions_impl,
    attrs = {
        "repart_d": attr.label_list(allow_files = [".d"], mandatory = True),
        "root": attr.label(allow_single_file = [".tar"], mandatory = True),
        "base": attr.label(allow_single_file = [".raw"]),
        "extras": attr.label_list(allow_files = [".tar"]),
        "sector_size": attr.int(default = 512),
        "_repart_script": attr.label(
            default = ":repart.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _image_impl(name, visibility, initrds, cmdline, sysexts, uki_modules, uki_firmwares, uki_name, **kwargs):
    extras = kwargs.pop("extras", None)
    if extras == None:
        extras = []
    if sysexts:
        bundle_sysexts(
            name = name + "_sysexts",
            sysexts = sysexts,
        )
        extras = extras + [":" + name + "_sysexts"]

    partitions(name = name + "_base", extras = extras, **kwargs)
    uki(
        name = name + "_uki",
        visibility = visibility,
        uki_name = uki_name,
        root = kwargs["root"],
        initrds = initrds,
        image = ":" + name + "_base",
        cmdline = cmdline,
        modules = uki_modules,
        firmwares = uki_firmwares,
    )
    tar(
        name = name + "_ukis",
        srcs = [":" + name + "_uki"],
        mutate = mutate(
            strip_prefix = paths.join(native.package_name(), name + "_uki"),
            package_dir = "/efi/EFI/Linux",
        ),
    )
    extras = extras + [":" + name + "_ukis"]

    partitions(
        name = name,
        visibility = visibility,
        base = name + "_base",
        extras = extras,
        **kwargs
    )

image = macro(
    implementation = _image_impl,
    inherit_attrs = partitions,
    attrs = {
        "base": None,
        "initrds": attr.label_list(allow_files = [".img"]),
        "sysexts": attr.label_list(allow_files = [".raw"]),
        "cmdline": attr.string_list(default = ["root=tmpfs"]),
        "uki_modules": attr.string_list(default = ["*"]),
        "uki_firmwares": attr.string_list(default = ["*"]),
        "uki_name": attr.string(default = "boot"),
    },
)
