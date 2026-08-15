"""mkosi toolchain rules."""

load("@bazel_skylib//lib:shell.bzl", "shell")

def _rpm_toolchain_impl(ctx):
    """Extrack packages from RPMs.

    Unlike `dnf_install`, this extracts to a plain dir, to avoid an expensive
    unpack before every tool call.
    """

    rpms = ctx.files.rpms
    out = ctx.actions.declare_directory(ctx.label.name + "/root")

    cmd = """
        set -euo pipefail
        shopt -s nullglob

        root=$(mktemp -d)
        rpm --install --root="$root" --nodeps --noorder --noscripts "$@"

        # Clean up dangling symlinks
        rm -r "$root"/usr/tmp "$root"/usr/lib/environment.d "$root"/usr/lib/.build-id

        # Round-trip via tar to avoid chown/chmod errors when unpacking into MacOS/Docker VFS
        tar -c --mode='u+rw' -C "$root" usr/ | tar -x --no-same-owner --no-same-permissions -C {out}
    """.format(out = shell.quote(out.path))

    args = ctx.actions.args()
    args.add_all(rpms)
    ctx.actions.run_shell(
        arguments = [args],
        command = cmd,
        inputs = rpms,
        mnemonic = "DnfDirInstall",
        outputs = [out],
    )

    # TODO: Do a proper chroot/bubblewrap, mounting in the working tree. That's
    # what mkosi does, and is more robust to e.g. Python calling scripts.
    mkfs_erofs = ctx.actions.declare_file(ctx.label.name + "/wrappers/mkfs.erofs")
    wrapper = """#!/usr/bin/bash

    root="$(dirname "$0")/../root"
    exec "$root"/usr/lib/ld-linux-aarch64.so.1 --library-path "$root"/usr/lib64 \\
        "$root"/usr/bin/mkfs.erofs "$@"
    """
    ctx.actions.write(output = mkfs_erofs, content = wrapper, is_executable = True)

    return [platform_common.ToolchainInfo(
        mkfs_erofs = mkfs_erofs,
        files = depset([out, mkfs_erofs]),
    )]

rpm_toolchain = rule(
    implementation = _rpm_toolchain_impl,
    attrs = {"rpms": attr.label(allow_files = [".rpm"])},
    exec_compatible_with = ["//:dnf"],
)
