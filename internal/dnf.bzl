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

def dnf_resolve(ctx, out, *, pkgs, release, config, repos):
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    cmd = """
        set -eu

        manifest=$(mktemp)
        dnf manifest new --manifest="$manifest" \
            --config={conf} --releasever={release} --setopt=reposdir={repos} \
            --setopt=install_weak_deps=False \
             {pkgs}

        yq -o json < "$manifest" > {out}
    """.format(
        release = release,
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        conf = config.path,
        repos = ",".join([shell.quote(p) for p in repo_dirs]),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "DnfResolve",
        outputs = [out],
        inputs = repos + [config],
        command = cmd,
        use_default_shell_env = False,
        execution_requirements = {
            "no-cache": "",
            "requires-network": "",
        },
    )

def _dnf_lockfile_impl(ctx):
    out = ctx.actions.declare_file("{name}.json".format(name = ctx.label.name))
    dnf_resolve(
        ctx,
        out,
        pkgs = ctx.attr.pkgs,
        release = ctx.attr.release,
        config = ctx.file._dnf_conf,
        repos = ctx.files._repos,
    )
    return [DefaultInfo(files = depset([out]))]

dnf_lockfile = rule(
    implementation = _dnf_lockfile_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
        "_dnf_conf": attr.label(
            default = "dnf/dnf.conf",
            allow_single_file = True,
        ),
        "_repos": attr.label(
            default = ":repos",
            allow_files = [".repo"],
        ),
    },
    exec_compatible_with = ["//:dnf"],
)

def _dnf_lockfile_update_impl(ctx):
    out = ctx.actions.declare_file("{name}.sh".format(name = ctx.label.name))
    cmd = """#!/usr/bin/env bash

        set -eu
        install -m u=rw,go=r {src} "$BUILD_WORKSPACE_DIRECTORY"/{dst}
    """.format(
        src = shell.quote(ctx.file.lock.short_path),
        dst = shell.quote(paths.join(ctx.label.package, ctx.attr.out)),
    )
    ctx.actions.write(content = cmd, output = out, is_executable = True)
    return [DefaultInfo(
        executable = out,
        runfiles = ctx.runfiles(files = [ctx.file.lock]),
    )]

dnf_lockfile_update = rule(
    implementation = _dnf_lockfile_update_impl,
    executable = True,
    attrs = {
        "lock": attr.label(
            allow_single_file = [".lock.json"],
            mandatory = True,
        ),
        "out": attr.string(mandatory = True),
    },
)
