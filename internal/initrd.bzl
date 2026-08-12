"""Rules for building initrds"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load(":dnf.bzl", "dnf_lockfile", "dnf_lockfile_test", "dnf_lockfile_update")
load(":root.bzl", "dnf_root")

def build_initrd(ctx, out, *, root, init = False):
    """Make an initrd-compatible CPIO archive.

    Args:
        ctx: build context
        out: output file location
        root: initrd root filesystem
        init: whether to symlink /init and /etc/initrd-release
    """

    cmds = ["set -eu"]
    if root.is_directory:
        cmds.append("root={root}".format(root = shell.quote(root.path)))
    else:
        cmds.append("""
            root=$(mktemp -d)
            tar -xf {root} -C "$root" .
        """.format(root = shell.quote(root.path)))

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
    ctx.actions.run_shell(
        mnemonic = "BuildInitrd",
        outputs = [out],
        inputs = [root],
        command = "\n".join(cmds),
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
    exec_compatible_with = ["@platforms//os:linux"],
)

def _initrd_impl(name, visibility, **kwargs):
    tags = kwargs.pop("tags", None) or []
    rpms = kwargs.pop("rpms")
    extra = kwargs.pop("extra")
    dnf_lockfile(
        name = name + ".lock",
        tags = tags + ["manual"],
        **kwargs
    )
    dnf_lockfile_update(
        name = name + ".lock.update",
        visibility = visibility,
        lock = ":" + name + ".lock",
        dst = name + ".lock.json",
        tags = tags + ["manual"],
    )
    dnf_lockfile_test(
        name = name + ".lock.test",
        visibility = visibility,
        size = "small",
        lock = ":" + name + ".lock",
        rpms = rpms,
        tags = tags,
        exec_properties = {
            "container-image": "docker://rules_mkosi:latest",
        },
    )
    dnf_root(
        name = name + "_root",
        rpms = rpms,
        extra = extra,
        tags = tags,
        **kwargs
    )
    cpio_archive(
        name = name,
        root = ":" + name + "_root",
        visibility = visibility,
        tags = tags,
    )

initrd = macro(
    implementation = _initrd_impl,
    inherit_attrs = dnf_root,
)
