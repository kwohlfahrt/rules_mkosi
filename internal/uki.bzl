"""Rules for building UKIs"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "ImageInfo", "KernelInfo")
load(":initrd.bzl", "cpio_archive")

def extract_modules(ctx, image, *, stub, modules, version, root):
    tc = ctx.toolchains["//toolchain:mkosi"]
    cmd = """
        set -eu

        tar -tf {root} \\
            | grep -x -E "./usr/lib/(modules|firmware|systemd/boot/efi)/" \\
            | tar -xf {root} -T -

        mapfile -t STUBS < <(find ./usr/lib/systemd/boot/efi -name "linux*.efi.stub")
        if [[ ${{#STUBS[@]}} -ne 1 ]]; then
            echo "Expected exactly one EFI stub, found ${{STUBS[@]}}" >&2
            exit 1
        fi

        mv "${{STUBS[0]}}" {stub}
        rm -r ./usr/lib/systemd

        mapfile -t KERNELS < <(find ./usr/lib/modules/ -name "vmlinuz")
        if [[ ${{#KERNELS[@]}} != 1 ]]; then
            echo "Expected exactly one kernel, found ${{#KERNELS[@]}}" >&2
            exit 1
        fi
        basename "$(dirname "${{KERNELS[0]}}")" > {version}

        mv "${{KERNELS[0]}}" {image}
        tar -cf {modules} ./usr
    """.format(
        root = shell.quote(root.path),
        image = shell.quote(image.path),
        stub = shell.quote(stub.path),
        modules = shell.quote(modules.path),
        version = shell.quote(version.path),
    )
    ctx.actions.run(
        mnemonic = "MkosiExtractKernel",
        executable = tc.sandbox,
        arguments = ["bash", "-c", cmd],
        outputs = [image, version, stub, modules],
        inputs = [root],
        tools = tc.files,
    )

def _kernel_impl(ctx):
    image = ctx.actions.declare_file("{name}.vmlinuz".format(name = ctx.label.name))
    version = ctx.actions.declare_file("{name}.version".format(name = ctx.label.name))
    stub = ctx.actions.declare_file("{name}.efi.stub".format(name = ctx.label.name))
    modules = ctx.actions.declare_file("{name}.modules.tar".format(name = ctx.label.name))
    extract_modules(
        ctx,
        image,
        modules = modules,
        stub = stub,
        version = version,
        root = ctx.file.root,
    )
    return [
        DefaultInfo(files = depset([modules])),
        KernelInfo(image = image, version = version, modules = modules, stub = stub),
    ]

kernel = rule(
    implementation = _kernel_impl,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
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
    out = ctx.actions.declare_file("{name}.efi".format(name = ctx.label.name))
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
    },
    toolchains = ["//toolchain:mkosi"],
)

def _uki_impl(name, visibility, root, **kwargs):
    initrds = kwargs.pop("initrds", [])
    kernel(
        name = name + "_kernel",
        root = root,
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
        "kernel": None,
    },
)
