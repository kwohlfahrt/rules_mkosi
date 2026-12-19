"""Rules for assembling image files"""

load("//:providers.bzl", "ImageInfo", "RootInfo")
load(":misc.bzl", "systemd_arch")
load(":root.bzl", "MODULE_FILTERS")
load(":uki.bzl", "uki")

def _partitions_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    arch = ctx.attr.root[RootInfo].arch
    os_release_flags = ctx.attr.root[RootInfo].os_release_flags

    partitions = ctx.actions.declare_directory(ctx.label.name) if ctx.attr.split else None
    img = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    hashes = ctx.actions.declare_file("{name}_hashes.json".format(name = ctx.label.name))

    inputs = [ctx.file._repart_script, ctx.file.root] + ctx.files.repart_d + ctx.files.extras
    outputs = [img, hashes]
    args = ctx.actions.args()
    args.add(ctx.file.root)
    args.add("--out", img.path)
    if partitions:
        args.add("--split")
        outputs.append(partitions)
    args.add("--hashes", hashes)
    args.add("--arch", systemd_arch(arch))
    args.add("--seed", ctx.attr.seed)

    if ctx.file.base != None:
        args.add("--base", ctx.file.base)
        inputs.append(ctx.file.base)
    if ctx.file.uki != None:
        name = ctx.attr.uki_name.format(
            architecture = systemd_arch(arch),
            **os_release_flags
        )
        args.add_all("--uki", [name, ctx.file.uki])
        inputs.append(ctx.file.uki)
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
        outputs = outputs,
        inputs = inputs,
        tools = tc.files,
        execution_requirements = tc.execution_requirements,
    )
    return [
        DefaultInfo(files = depset([img])),
        OutputGroupInfo(
            partitions = depset([partitions] if partitions else []),
            ukis = depset([ctx.file.uki] if ctx.file.uki != None else []),
        ),
        ImageInfo(
            hashes = hashes,
            sector_size = sector_size,
            # Multi-arch images are not supported (yet).
            architectures = [arch],
            os_release_flags = os_release_flags,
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
        "root": attr.label(
            allow_single_file = [".tar"],
            mandatory = True,
            providers = [RootInfo],
        ),
        "base": attr.label(allow_single_file = [".raw"]),
        "uki_name": attr.string(
            default = "boot",
            doc = "The name of the UKI, formatted with `architecture` and `os-release` flags.",
        ),
        "uki": attr.label(allow_single_file = [".efi"]),
        "extras": attr.label_list(
            allow_files = [".tar"],
            doc = "Extra archives to unpack on top of the root filesystem. All files will be owned by `root:root`.",
        ),
        "sector_size": attr.int(
            default = 0,
            doc = "Disk sector size, as passed to `systemd-repart --sector-size`",
        ),
        "seed": attr.string(default = "random", doc = "Seed, as passed to `systemd-repart --seed`."),
        "split": attr.bool(default = True, doc = "Whether to produce a split partitions."),
        "_repart_script": attr.label(
            default = ":repart.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _image_impl(name, visibility, initrds, cmdline, uki_name, uki_modules, uki_firmwares, **kwargs):
    extras = kwargs.pop("extras", None)
    split = kwargs.pop("split")
    tags = kwargs.get("tags") or []
    if extras == None:
        extras = []

    _partitions(
        name = name + "_base",
        extras = extras,
        uki_name = uki_name,
        split = False,
        **kwargs
    )
    uki(
        name = name + "_uki",
        visibility = visibility,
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
        uki_name = uki_name,
        uki = ":" + name + "_uki",
        split = split,
        **kwargs
    )

image = macro(
    implementation = _image_impl,
    doc = "Build a disk image from a root filesystem, including a bootable UKI.",
    inherit_attrs = _partitions,
    attrs = {
        "base": None,
        "uki": None,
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
