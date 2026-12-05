"""Rules for assembling image files"""

load("//:providers.bzl", "ImageInfo", "RootInfo")
load(":sysext.bzl", "bundle_sysexts")
load(":uki.bzl", "uki")

def _partitions_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]

    partitions = ctx.actions.declare_directory(ctx.label.name)
    img = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    hashes = ctx.actions.declare_file("{name}_hashes.json".format(name = ctx.label.name))

    if ctx.attr.image_name != "":
        name = ctx.attr.image_name.format(**ctx.attr.root[RootInfo].os_release_flags)
    else:
        name = ctx.label.name

    inputs = [ctx.file._repart_script, ctx.file.root] + ctx.files.repart_d + ctx.files.extras + ctx.files.ukis
    args = ctx.actions.args()
    args.add(ctx.file.root)
    args.add("--out", partitions.path)
    args.add("--hashes", hashes)
    args.add("--name", name)
    if ctx.attr.seed:
        args.add("--seed", ctx.attr.seed)

    if ctx.file.base != None:
        args.add("--base", ctx.file.base)
        inputs.append(ctx.file.base)
    args.add_all(ctx.files.ukis, before_each = "--uki")
    args.add_all(ctx.files.extras, before_each = "--extra")
    args.add_all(ctx.files.repart_d, before_each = "--definitions", expand_directories = False)
    if ctx.attr.sector_size:
        sector_size = ctx.attr.sector_size
        args.add("--sector-size", sector_size)
    else:
        sector_size = 512
        # Don't pass `sector_size` to `systemd-repart`, to get the default
        # 512-byte GPT sector size with 4096-byte filesystem sector size.

    ctx.actions.run(
        mnemonic = "MkosiRepart",
        executable = tc.sandbox,
        arguments = [ctx.file._repart_script.path, args],
        outputs = [img, hashes, partitions],
        inputs = inputs,
        tools = tc.files,
    )
    return [
        DefaultInfo(files = depset([img])),
        OutputGroupInfo(
            partitions = depset([partitions]),
            ukis = depset(ctx.files.ukis),
        ),
        ImageInfo(
            hashes = hashes,
            sector_size = sector_size,
        ),
    ]

partitions = rule(
    implementation = _partitions_impl,
    attrs = {
        "repart_d": attr.label_list(allow_files = [".d"], mandatory = True),
        "root": attr.label(allow_single_file = [".tar"], providers = [RootInfo], mandatory = True),
        "base": attr.label(allow_single_file = [".raw"]),
        "ukis": attr.label_list(allow_files = [".efi"]),
        "extras": attr.label_list(allow_files = [".tar"]),
        "sector_size": attr.int(default = 0),
        "seed": attr.string(),
        "image_name": attr.string(),
        "_repart_script": attr.label(
            default = ":repart.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _image_impl(name, visibility, initrds, cmdline, sysexts, uki_modules, uki_firmwares, **kwargs):
    extras = kwargs.pop("extras", None)
    image_name = kwargs.pop("image_name", None)
    tags = kwargs.get("tags") or []
    if extras == None:
        extras = []

    bundle_sysexts(
        name = name + "_sysexts",
        sysexts = sysexts,
        tags = tags,
    )
    extras = extras + [":" + name + "_sysexts"]

    partitions(name = name + "_base", extras = extras, **kwargs)
    uki(
        name = name + "_uki",
        visibility = visibility,
        uki_name = image_name,
        root = kwargs["root"],
        initrds = initrds,
        image = ":" + name + "_base",
        cmdline = cmdline,
        modules = uki_modules,
        firmwares = uki_firmwares,
        tags = tags,
    )
    partitions(
        name = name,
        visibility = visibility,
        base = name + "_base",
        extras = extras,
        ukis = [":" + name + "_uki"],
        image_name = image_name,
        **kwargs
    )

image = macro(
    implementation = _image_impl,
    inherit_attrs = partitions,
    attrs = {
        "base": None,
        "ukis": None,
        "initrds": attr.label_list(allow_files = [".img"]),
        "sysexts": attr.label_list(allow_files = [".raw"]),
        "cmdline": attr.string_list(default = ["root=tmpfs"]),
        "uki_modules": attr.string_list(default = ["*"]),
        "uki_firmwares": attr.string_list(default = ["*"]),
    },
)
