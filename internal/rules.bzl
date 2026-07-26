"""Rules for builiding disk images"""

load("@bazel_skylib//lib:shell.bzl", "shell")

def _dnf_root_impl(ctx):
    out = ctx.actions.declare_directory(ctx.label.name)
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
)

def dnf_install(ctx, *, pkgs, out):
    cmd = """
        dnf install -y --use-host-config --installroot="$(realpath {out})" {pkgs}
        find {out} -xtype l -delete
    """.format(
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "DnfInstall",
        outputs = [out],
        inputs = [],
        command = cmd,
        use_default_shell_env = True,
    )
