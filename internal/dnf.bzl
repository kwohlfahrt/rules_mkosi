"""Rules for managing DNF packages"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")

def dnf_install(ctx, out, *, pkgs, release, config, repos):
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    cmd = """
        set -eu

        root=$(mktemp -d)
        dnf install --assumeyes --installroot="$root" \
            --config={conf} --releasever={release} --setopt=reposdir={repos} \
            --setopt=install_weak_deps=False \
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
