"""Rules for building UKIs"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "ImageInfo", "KernelInfo")
load(":initrd.bzl", "cpio_archive")

def _kernel_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    image = ctx.actions.declare_file("{name}.vmlinuz".format(name = ctx.label.name))
    version = ctx.actions.declare_file("{name}.version".format(name = ctx.label.name))
    stub = ctx.actions.declare_file("{name}.efi.stub".format(name = ctx.label.name))
    modules = ctx.actions.declare_file("{name}.modules.tar".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(ctx.file.root)
    args.add("--image", image)
    args.add("--version", version)
    args.add("--stub", stub)
    args.add("--modules", modules)
    args.add_all(ctx.attr.modules, before_each = "--module")
    args.add_all(ctx.attr.firmwares, before_each = "--firmware")

    ctx.actions.run(
        mnemonic = "MkosiExtractKernel",
        executable = tc.sandbox,
        arguments = [ctx.file._extract_script.path, args],
        outputs = [image, version, stub, modules],
        inputs = [ctx.file.root, ctx.file._extract_script, ctx.file._filter_script],
        tools = tc.files,
        env = {
            "FILTER_SCRIPT": ctx.file._filter_script.path,
        },
    )
    return [
        DefaultInfo(files = depset([modules])),
        KernelInfo(image = image, version = version, modules = modules, stub = stub),
    ]

kernel = rule(
    implementation = _kernel_impl,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
        "modules": attr.string_list(default = ["*"]),
        "firmwares": attr.string_list(default = ["*"]),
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

def run_ukify(ctx, out, *, kernel, initrds, cmdline, hashes):
    """Assemble a UKI"""

    tc = ctx.toolchains["//toolchain:mkosi"]
    inputs = [kernel.version]
    cmds = ["""
        set -eu
        cmdline=({cmdline})

        version=$(cat {version})
    """.format(
        cmdline = " ".join([shell.quote(c) for c in cmdline]),
        version = shell.quote(kernel.version.path),
    )]
    if hashes != None:
        inputs.append(hashes)
        cmds.append("""
            usrhash=$(yq '.[] | select(.type == "usr-arm64").roothash' < {hashes})
            cmdline+=("usrhash=$usrhash")
        """.format(hashes = shell.quote(hashes.path)))

    inputs.extend([kernel.image, kernel.stub])
    inputs.extend(initrds)
    cmds.append("""
        ukify build --output={out} --stub={stub} --linux={linux} {initrds} \
            --uname="$version" --cmdline="${{cmdline[*]}}"
    """.format(
        linux = shell.quote(kernel.image.path),
        stub = shell.quote(kernel.stub.path),
        initrds = " ".join([
            "--initrd={initrd}".format(initrd = shell.quote(initrd.path))
            for initrd in initrds
        ]),
        out = shell.quote(out.path),
    ))
    ctx.actions.run(
        mnemonic = "MkosiUkify",
        executable = tc.sandbox,
        arguments = ["bash", "-c", "\n".join(cmds)],
        outputs = [out],
        inputs = inputs,
        tools = tc.files,
    )

def _ukify_impl(ctx):
    kernel = ctx.attr.kernel[KernelInfo]
    image = ctx.attr.image[ImageInfo]
    out = ctx.actions.declare_file("{name}/{uki_name}.efi".format(
        name = ctx.label.name,
        uki_name = ctx.attr.uki_name,
    ))
    run_ukify(
        ctx,
        out,
        kernel = kernel,
        initrds = ctx.files.initrds,
        cmdline = ctx.attr.cmdline,
        hashes = image.hashes,
    )
    return [DefaultInfo(files = depset([out]))]

ukify = rule(
    implementation = _ukify_impl,
    attrs = {
        "initrds": attr.label_list(allow_files = [".img"]),
        "kernel": attr.label(providers = [KernelInfo]),
        "cmdline": attr.string_list(default = ["root=tmpfs"]),
        "image": attr.label(providers = [ImageInfo]),
        "uki_name": attr.string(default = "boot"),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _uki_impl(name, visibility, modules, firmwares, root, **kwargs):
    initrds = kwargs.pop("initrds", [])
    kernel(
        name = name + "_kernel",
        root = root,
        modules = modules,
        firmwares = firmwares,
    )
    cpio_archive(
        name = name + "_modules",
        root = name + "_kernel",
        init = False,
    )
    ukify(
        name = name,
        visibility = visibility,
        kernel = ":" + name + "_kernel",
        initrds = initrds + [":{name}_modules".format(name = name)],
        **kwargs
    )

uki = macro(
    implementation = _uki_impl,
    inherit_attrs = ukify,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
        "modules": attr.string_list(default = ["*"]),
        "firmwares": attr.string_list(default = ["*"]),
        "kernel": None,
    },
)
