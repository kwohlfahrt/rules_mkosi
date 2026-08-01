"""Rules for builiding disk images"""

load("@bazel_skylib//lib:shell.bzl", "shell")

def _dnf_root_impl(ctx):
    # Produce a tar file, because Bazel doesn't tolerate dangling symlinks in a directory
    out = ctx.actions.declare_file("{name}.tar".format(name=ctx.label.name))
    dnf_install(
        ctx,
        pkgs = ctx.attr.pkgs,
        out = out,
    )
    return [DefaultInfo(files = depset([out]))]

dnf_root = rule(
    implementation = _dnf_root_impl,
    attrs = {
        "pkgs": attr.string_list(),
    },
    exec_compatible_with = ["//:dnf"]
)

# "--setopt=reposdir=/etc/yum.repos.d",

def dnf_install(ctx, *, pkgs, out):
    cmd = """
        set -eu

        root=$(mktemp -d)
        dnf install --assumeyes --use-host-config --installroot="$root" {pkgs}
        tar -cf {out} -C "$root" .
    """.format(
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "DnfInstall",
        outputs = [out],
        inputs = [],
        command = cmd,
        use_default_shell_env = False,
    )
