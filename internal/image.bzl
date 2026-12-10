"""Rules for assembling image files"""

load("//:providers.bzl", "ImageInfo", "RootInfo")
load(":misc.bzl", "SYSTEMD_ARCH", "SYSTEMD_ARCHITECTURES")
load(":root.bzl", "MODULE_FILTERS")
load(":uki.bzl", "uki")

def _partitions_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]

    partitions = ctx.actions.declare_directory(ctx.label.name)
    img = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    hashes = ctx.actions.declare_file("{name}_hashes.json".format(name = ctx.label.name))

    os_release_flags = ctx.attr.root[RootInfo].os_release_flags if ctx.attr.root else {}
    if ctx.attr.image_name != "":
        name = ctx.attr.image_name.format(**os_release_flags)
    else:
        name = ctx.label.name

    inputs = [ctx.file._repart_script, ctx.file.root] + ctx.files.repart_d + ctx.files.extras + ctx.files.ukis
    args = ctx.actions.args()
    if ctx.file.root:
        args.add(ctx.file.root)
    args.add("--out", partitions.path)
    args.add("--hashes", hashes)
    args.add("--name", name)
    args.add("--arch", ctx.attr.arch)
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

_partitions = rule(
    implementation = _partitions_impl,
    attrs = {
        "repart_d": attr.label_list(
            allow_files = [".d"],
            mandatory = True,
            doc = "`systemd-repart` directories for the image build.",
        ),
        "arch": attr.string(values = SYSTEMD_ARCHITECTURES.values(), mandatory = True),
        "root": attr.label(allow_single_file = [".tar"], providers = [RootInfo]),
        "base": attr.label(allow_single_file = [".raw"]),
        "ukis": attr.label_list(allow_files = [".efi"]),
        "extras": attr.label_list(
            allow_files = [".tar"],
            doc = "Extra archives to unpack on top of the root filesystem.",
        ),
        "sector_size": attr.int(
            default = 0,
            doc = "Disk sector size, as passed to `systemd-repart --sector-size`",
        ),
        "seed": attr.string(default = "random", doc = "Seed, as passed to `systemd-repart --seed`"),
        "image_name": attr.string(
            doc = "Name for the generated image and partitions, formatted with the root's `os_release` flags.",
        ),
        "_repart_script": attr.label(
            default = ":repart.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _image_impl(name, visibility, initrds, cmdline, uki_modules, uki_firmwares, **kwargs):
    extras = kwargs.pop("extras", None)
    image_name = kwargs.pop("image_name", None)
    tags = kwargs.get("tags") or []
    if extras == None:
        extras = []

    _partitions(
        name = name + "_base",
        extras = extras,
        arch = SYSTEMD_ARCH,
        **kwargs
    )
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
    _partitions(
        name = name,
        visibility = visibility,
        base = name + "_base",
        extras = extras,
        ukis = [":" + name + "_uki"],
        image_name = image_name,
        arch = SYSTEMD_ARCH,
        **kwargs
    )

image = macro(
    implementation = _image_impl,
    doc = "Build a disk image from a root filesystem, including a bootable UKI.",
    inherit_attrs = _partitions,
    attrs = {
        "base": None,
        "ukis": None,
        "arch": None,
        "root": attr.label(
            allow_single_file = [".tar"],
            providers = [RootInfo],
            mandatory = True,  # required, unlike for partitions
        ),
        "initrds": attr.label_list(
            allow_files = [".img"],
            doc = "Initrds to add to the built UKI.",
        ),
        "cmdline": attr.string_list(
            default = ["root=tmpfs"],
            doc = "Kernel command line for the UKI.",
        ),
    } | {"uki_" + k: attr for k, attr in MODULE_FILTERS.items()},
)
