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
        # FIXME: Re-enable disable signature checking
        rpm --define "_pkgverify_level digest" --install --root="$root" --nodeps --noorder --noscripts "$@"

        # Clean up dangling symlinks
        rm -rf "$root"/usr/tmp "$root"/usr/lib/environment.d "$root"/usr/lib/.build-id

        # Round-trip via tar to avoid chown/chmod errors when unpacking into MacOS/Docker VFS
        tar -c --mode='u+rw' -C "$root" usr/ | tar -x --no-same-owner --no-same-permissions -C {out}
    """.format(out = shell.quote(out.path))

    args = ctx.actions.args()
    args.add_all(rpms)
    ctx.actions.run_shell(
        arguments = [args],
        command = cmd,
        inputs = rpms,
        mnemonic = "MkosiDnfDirInstall",
        outputs = [out],
    )

    sandbox = ctx.actions.declare_file(ctx.label.name + "/sandbox")
    ctx.actions.expand_template(
        template = ctx.file._template,
        output = sandbox,
        substitutions = {"{TOOLSTREE}": out.path},
        is_executable = True,
    )

    return [platform_common.ToolchainInfo(
        sandbox = sandbox,
        files = depset([out, sandbox]),
    )]

rpm_toolchain = rule(
    implementation = _rpm_toolchain_impl,
    attrs = {
        "rpms": attr.label(allow_files = [".rpm"]),
        "_template": attr.label(allow_single_file = True, default = ":sandbox"),
    },
    exec_compatible_with = ["//platforms:dnf"],
)
