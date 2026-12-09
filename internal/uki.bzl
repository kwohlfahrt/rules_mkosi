"""Rules for building UKIs"""

load("//:providers.bzl", "ImageInfo", "KernelInfo", "RootInfo")
load(":initrd.bzl", "cpio_archive")
load(":misc.bzl", "SYSTEMD_ARCH", "SYSTEMD_ARCHITECTURES")
load(":root.bzl", "MODULE_FILTERS")

def _kernel_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    root = ctx.attr.root[RootInfo]
    image = ctx.actions.declare_file("{name}.vmlinuz".format(name = ctx.label.name))
    version = ctx.actions.declare_file("{name}.version".format(name = ctx.label.name))
    modules = ctx.actions.declare_file("{name}.modules.tar".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(root.modules)
    args.add("--image", image)
    args.add("--version", version)
    args.add("--modules", modules)
    args.add_all(ctx.attr.modules, before_each = "--module")
    args.add_all(ctx.attr.firmwares, before_each = "--firmware")

    ctx.actions.run(
        mnemonic = "MkosiExtractKernel",
        executable = tc.sandbox,
        arguments = [ctx.file._extract_script.path, args],
        outputs = [image, version, modules],
        inputs = [root.modules, ctx.file._extract_script, ctx.file._filter_script],
        tools = tc.files,
        env = {
            "FILTER_SCRIPT": ctx.file._filter_script.path,
        },
    )
    return [
        DefaultInfo(files = depset([modules])),
        KernelInfo(
            image = image,
            version = version,
            modules = modules,
            stub = root.efi,
            arch = ctx.attr.arch,
        ),
    ]

_kernel = rule(
    implementation = _kernel_impl,
    attrs = {
        "root": attr.label(providers = [RootInfo]),
        "modules": attr.string_list(default = ["*"]),
        "firmwares": attr.string_list(default = ["*"]),
        "arch": attr.string(values = SYSTEMD_ARCHITECTURES.values(), mandatory = True),
        "_extract_script": attr.label(
            default = ":extract_modules.sh",
            allow_single_file = [".sh"],
        ),
        "_filter_script": attr.label(
            default = ":filter_modules.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _ukify_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    kernel = ctx.attr.kernel[KernelInfo]
    image = ctx.attr.image[ImageInfo]
    root = ctx.attr.root[RootInfo]
    if ctx.attr.uki_name != "":
        name = ctx.attr.uki_name.format(**root.os_release_flags)
    else:
        name = ctx.label.name
    out = ctx.actions.declare_file("{name}.efi".format(name = name))

    inputs = [ctx.file._ukify_script, kernel.version, kernel.image, kernel.stub, root.os_release] + ctx.files.initrds
    args = ctx.actions.args()
    args.add("--out", out)
    args.add("--version", kernel.version)
    args.add("--linux", kernel.image)
    args.add("--arch", kernel.arch)
    args.add("--stub", kernel.stub)
    args.add_all(ctx.files.initrds, before_each = "--initrd")
    args.add("--os-release", root.os_release)
    args.add_all(ctx.attr.cmdline)
    if image.hashes != None:
        inputs.append(image.hashes)
        args.add("--hashes", image.hashes)

    ctx.actions.run(
        mnemonic = "MkosiUkify",
        executable = tc.sandbox,
        arguments = [ctx.file._ukify_script.path, args],
        outputs = [out],
        inputs = inputs,
        tools = tc.files,
    )
    return [DefaultInfo(files = depset([out]))]

ukify = rule(
    implementation = _ukify_impl,
    attrs = {
        "initrds": attr.label_list(allow_files = [".img"]),
        "kernel": attr.label(providers = [KernelInfo]),
        "cmdline": attr.string_list(default = ["root=tmpfs"]),
        "image": attr.label(
            providers = [ImageInfo],
            doc = "Disk image, verity partition hashes will be injected to the command-line.",
        ),
        "uki_name": attr.string(doc = "File name of the UKI, formatted with the root's `os-release` flags."),
        "root": attr.label(providers = [RootInfo]),
        "_ukify_script": attr.label(
            default = ":ukify.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _uki_impl(name, visibility, modules, firmwares, root, **kwargs):
    initrds = kwargs.pop("initrds", [])
    tags = kwargs.get("tags") or []
    _kernel(
        name = name + "_kernel",
        root = root,
        modules = modules,
        firmwares = firmwares,
        arch = SYSTEMD_ARCH,
        tags = tags,
    )
    cpio_archive(
        name = name + "_modules",
        root = name + "_kernel",
        init = False,
        tags = tags,
    )
    ukify(
        name = name,
        visibility = visibility,
        kernel = ":" + name + "_kernel",
        initrds = initrds + [":{name}_modules".format(name = name)],
        root = root,
        **kwargs
    )

uki = macro(
    implementation = _uki_impl,
    doc = "Build a UKI",
    inherit_attrs = ukify,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"], providers = [RootInfo]),
        "kernel": None,
    } | MODULE_FILTERS,
)
