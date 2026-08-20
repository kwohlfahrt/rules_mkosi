"""Rules for building UKIs"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "ImageInfo", "KernelInfo")
load(":initrd.bzl", "build_initrd")

def extract_kernel(ctx, image, *, stub, modules, version, root):
    tc = ctx.toolchains["//toolchain:mkosi"]
    cmd = """
        set -eu

        mapfile -t STUBS < <(tar -tf {root} |
            grep '^\\./usr/lib/systemd/boot/efi/linux.*\\.efi\\.stub$')
        if [[ ${{#STUBS[@]}} -ne 1 ]]; then
            echo "Expected exactly one EFI stub, found ${{STUBS[@]}}" >&2
            exit 1
        fi

        tar -xf {root} -O "${{STUBS[0]}}" > {stub}

        mapfile -t VERSIONS < <(tar -tf {root} |
            sed -nE 's#^(\\./)?usr/lib/modules/([^/]+)/vmlinuz$#\\2#p')
        if [[ ${{#VERSIONS[@]}} != 1 ]]; then
            echo "Expected exactly one kernel, found ${{#KERNELS[@]}}" >&2
            exit 1
        fi

        echo "${{VERSIONS[0]}}" > {version}

        MODULES=./usr/lib/modules/${{VERSIONS[0]}}/
        tar -xf {root} "$MODULES"
        find "$MODULES" -xtype l -delete

        mv "$MODULES"/vmlinuz {image}
        mv ./usr {modules}/usr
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
    modules = ctx.actions.declare_directory("{name}.modules".format(name = ctx.label.name))
    extract_kernel(
        ctx,
        image,
        modules = modules,
        stub = stub,
        version = version,
        root = ctx.file.root,
    )
    return [
        DefaultInfo(files = depset([image, version])),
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
    modules = ctx.actions.declare_file("{name}-modules.img".format(name = ctx.label.name))
    build_initrd(
        ctx,
        modules,
        root = kernel.modules,
        init = False,
    )
    image = ctx.attr.image[ImageInfo]
    out = ctx.actions.declare_file("{name}.efi".format(name = ctx.label.name))
    run_ukify(
        ctx,
        out,
        kernel = kernel,
        initrds = ctx.files.initrds + [modules],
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
    kernel(
        name = name + "_kernel",
        root = root,
    )
    ukify(
        name = name,
        visibility = visibility,
        kernel = ":" + name + "_kernel",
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
