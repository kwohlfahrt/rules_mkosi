"""Rules for building initrds"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load(":dnf.bzl", "locked_rpms")
load(":root.bzl", "dnf_root")

def build_initrd(ctx, out, *, root, init = False):
    """Make an initrd-compatible CPIO archive.

    Args:
        ctx: build context
        out: output file location
        root: initrd root filesystem
        init: whether to symlink /init and /etc/initrd-release
    """

    tc = ctx.toolchains["//toolchain:mkosi"]
    cmds = ["""
        set -eu

        root=$(mktemp -d)
        tar -xf {root} -C "$root" .
    """.format(root = shell.quote(root.path))]

    if init:
        cmds.append("""
            [[ -e "$root"/usr/lib/systemd/system ]] || { echo "missing /usr/lib/systemd" >&2; exit 1; }
            ln -sf usr/lib/systemd/systemd "$root"/init
            ln -sf os-release "$root"/etc/initrd-release
        """)

    cmds.append("""
        (cd "$root" && find .) \
            | cpio --create --format=newc --quiet \
                --reproducible --renumber-inodes --owner=0:0 \
                --directory "$root" \
            | zstd > {out}
    """.format(out = shell.quote(out.path)))
    ctx.actions.run(
        mnemonic = "MkosiBuildInitrd",
        executable = tc.sandbox,
        arguments = ["bash", "-c", "\n".join(cmds)],
        outputs = [out],
        inputs = [root],
        tools = tc.files,
    )

def _cpio_archive_impl(ctx):
    if not ctx.file.root.is_directory and not ctx.file.root.path.endswith(".tar"):
        fail("Expected directory or .tar input, got {path}".format(path = ctx.file.root.path))

    out = ctx.actions.declare_file("{name}.img".format(name = ctx.label.name))
    build_initrd(
        ctx,
        out,
        root = ctx.file.root,
        init = ctx.attr.init,
    )
    return [DefaultInfo(files = depset([out]))]

cpio_archive = rule(
    implementation = _cpio_archive_impl,
    attrs = {
        "root": attr.label(allow_single_file = True),
        "init": attr.bool(default = True),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _initrd_impl(name, visibility, **kwargs):
    extras = kwargs.pop("extras")
    modules = kwargs.pop("modules")
    firmwares = kwargs.pop("firmwares")
    os_release = kwargs.pop("os_release")
    os_release_flags = kwargs.pop("os_release_flags")
    locked_rpms(name = name + ".lock", **kwargs)
    dnf_root(
        name = name + "_root",
        extras = extras,
        modules = modules,
        firmwares = firmwares,
        os_release = os_release,
        os_release_flags = os_release_flags,
        **kwargs
    )
    cpio_archive(
        name = name,
        root = ":" + name + "_root",
        visibility = visibility,
    )

initrd = macro(
    implementation = _initrd_impl,
    inherit_attrs = dnf_root,
)
