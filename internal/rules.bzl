"""Rules for builiding disk images"""

load(":actions.bzl", "convert_cpio", "dnf_install", "extract_kernel", "repart", "run_ukify")
load(":providers.bzl", "KernelInfo")

def _dnf_root_impl(ctx):
    # Produce a tar file, because Bazel doesn't tolerate dangling symlinks in a directory
    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))
    dnf_install(
        ctx,
        out,
        pkgs = ctx.attr.pkgs,
        release = ctx.attr.release,
        config = ctx.file._dnf_conf,
        repos = ctx.files._repos,
    )
    return [DefaultInfo(files = depset([out]))]

# TODO: Improve hermeticity with lockfiles.
dnf_root = rule(
    implementation = _dnf_root_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
        "_dnf_conf": attr.label(
            default = "dnf/dnf.conf",
            allow_single_file = True,
        ),
        "_repos": attr.label(
            default = ":repos",
            allow_files = [".repo"],
        ),
    },
    exec_compatible_with = ["//:dnf"],
)

def _cpio_archive_impl(ctx):
    out = ctx.actions.declare_file("{name}.img".format(name = ctx.label.name))
    convert_cpio(
        ctx,
        out,
        root = ctx.file.root,
    )
    return [DefaultInfo(files = depset([out]))]

cpio_archive = rule(
    implementation = _cpio_archive_impl,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
    },
    exec_compatible_with = ["@platforms//os:linux"],
)

def _kernel_impl(ctx):
    image = ctx.actions.declare_file("{name}.vmlinuz".format(name = ctx.label.name))
    version = ctx.actions.declare_file("{name}.version".format(name = ctx.label.name))
    extract_kernel(
        ctx,
        image,
        version = version,
        root = ctx.file.root,
    )
    return [
        DefaultInfo(files = depset([image, version])),
        KernelInfo(image = image, version = version),
    ]

kernel = rule(
    implementation = _kernel_impl,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
    },
    exec_compatible_with = ["@platforms//os:linux"],
)

def _ukify_impl(ctx):
    kernel = ctx.attr.kernel[KernelInfo]
    out = ctx.actions.declare_file("{name}.efi".format(name = ctx.label.name))
    run_ukify(
        ctx,
        out,
        kernel = kernel,
        initrds = ctx.files.initrds,
        cmdline = ctx.attr.cmdline,
    )
    return [DefaultInfo(files = depset([out]))]

ukify = rule(
    implementation = _ukify_impl,
    attrs = {
        "initrds": attr.label_list(allow_files = [".img"]),
        "kernel": attr.label(providers = [KernelInfo]),
        "cmdline": attr.string(default = "root=tmpfs mount.usr=dissect"),
    },
    exec_compatible_with = ["@platforms//os:linux"],
)

def _image_impl(ctx):
    out = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    repart(
        ctx,
        out,
        uki = ctx.file.uki,
        root = ctx.file.root,
        repart_d = ctx.file._repart_d,
    )
    return [DefaultInfo(files = depset([out]))]

image = rule(
    implementation = _image_impl,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
        "uki": attr.label(allow_single_file = [".efi"]),
        "_repart_d": attr.label(
            default = "repart.d",
            allow_single_file = [".d"],
        ),
    },
    exec_compatible_with = ["@platforms//os:linux"],
)
