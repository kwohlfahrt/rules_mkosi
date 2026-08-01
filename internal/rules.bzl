"""Rules for builiding disk images"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("@bazel_skylib//lib:paths.bzl", "paths")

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

def dnf_install(ctx, out, *, pkgs, release, config, repos):
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    cmd = """
        set -eu

        root=$(mktemp -d)
        dnf install --assumeyes --installroot="$root" \
            --releasever={release} --config={conf} --setopt=reposdir={repos} \
             {pkgs}
        tar -cf {out} -C "$root" .
    """.format(
        release = release,
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        conf = config.path,
        repos = ",".join([shell.quote(p) for p in repo_dirs]),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "DnfInstall",
        outputs = [out],
        inputs = repos + [config],
        command = cmd,
        use_default_shell_env = False,
        execution_requirements = {
            "no-cache": "",
            "requires-network": "",
        },
    )
