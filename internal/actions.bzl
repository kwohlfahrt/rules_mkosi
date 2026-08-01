"""Actions for building disk images."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")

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

def convert_cpio(ctx, out, *, root):
    cmd = """
        set -eu

        root=$(mktemp -d)
        tar -xf {root} -C "$root" .

        (cd "$root" && find .) \
            | cpio --create --format=newc --quiet \
                --reproducible --renumber-inodes --owner=0:0 \
                --directory "$root" > {out}
    """.format(
        root = shell.quote(root.path),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "ConvertCpio",
        outputs = [out],
        inputs = [root],
        command = cmd,
        use_default_shell_env = False,
    )
