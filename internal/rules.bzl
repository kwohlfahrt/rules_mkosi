"""Rules for builiding disk images"""

load(":actions.bzl", "dnf_install", "convert_cpio")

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

dnf_root = rule(
    implementation = _dnf_root_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
        "_dnf_conf": attr.label(
            default = "//internal/dnf:dnf.conf",
            allow_single_file = True,
        ),
        "_repos": attr.label(
            default = "//internal/dnf:repos",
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
