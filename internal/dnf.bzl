"""Rules for managing DNF packages"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")
load("@bazel_skylib//rules:diff_test.bzl", "diff_test")
load("//:providers.bzl", "RpmsInfo")

def dnf_install(ctx, script, out, *, rpms, keys):
    """Install packages from DNF into an installroot.

    Install without running scripts or filetriggers. This gives us a clean
    partial root for building sysexts.
    """

    # If we need the base root (e.g. to run scripts), we could do one of:
    # - query the RPMDB for installed files in the base & overlay packages
    # - output a file content manfiest (path/checksum) from the base, and compare
    # - use overlayfs when installing (like mkosi)
    # FWIW, mkosi just discards everything from the overlay that is also present
    # in the base.
    tc = ctx.toolchains["//toolchain:mkosi"]

    args = ctx.actions.args()
    args.add("--out", out)
    args.add_all(keys, before_each = "--key")
    args.add_all(rpms)
    ctx.actions.run(
        mnemonic = "MkosiDnfInstall",
        executable = tc.sandbox,
        arguments = [script.path, args],
        outputs = [out],
        inputs = depset([script], transitive = [keys, rpms]),
        tools = tc.files,
    )

def _dnf_lockfile_impl(ctx):
    out = ctx.actions.declare_file("{name}.json".format(name = ctx.label.name))

    tc = ctx.toolchains["//toolchain:mkosi"]
    repo_dirs = set([paths.dirname(r.path) for r in ctx.files.repos])

    args = ctx.actions.args()
    args.add_all(ctx.attr.pkgs)
    args.add("--out", out)

    inputs = [ctx.file._resolve_script, ctx.file.dnf_conf] + ctx.files.repos
    args.add("--config", ctx.file.dnf_conf)
    args.add_all(list(repo_dirs), before_each = "--repos")

    if ctx.file.baseroot != None:
        # TODO: Build only the rpmdb from the root for overlays
        # rpm --justdb --install --root="$db" --nodeps --noscripts <rpms>
        inputs.append(ctx.file.baseroot)
        args.add("--baseroot", ctx.file.baseroot)

    if ctx.attr.koji_urls:
        koji_urls = ctx.actions.declare_file("{name}-koji.json".format(name = ctx.label.name))
        ctx.actions.write(koji_urls, json.encode(ctx.attr.koji_urls))
        inputs.append(koji_urls)
        args.add("--koji-urls", koji_urls)

    metadata = ctx.actions.declare_file("{name}-meta.json".format(name = ctx.label.name))
    ctx.actions.write(metadata, json.encode({"pkgs": ctx.attr.pkgs, "release": ctx.attr.release}))
    inputs.append(metadata)
    args.add("--metadata", metadata)

    ctx.actions.run(
        mnemonic = "MkosiDnfResolve",
        executable = tc.sandbox,
        arguments = [ctx.file._resolve_script.path, args],
        outputs = [out],
        inputs = inputs,
        tools = tc.files,
        # See rpm-software-management/dnf5#2846
        env = {"DNF_VAR_releasever": ctx.attr.release},
        execution_requirements = {
            "no-cache": "",
            "requires-network": "",
        },
    )

    return [DefaultInfo(files = depset([out]))]

dnf_lockfile = rule(
    implementation = _dnf_lockfile_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "45"),
        # Repo id -> package root of the Koji instance that archives the repo's
        # builds. Fetches fall back to it when the mirrors no longer carry a
        # locked package.
        "koji_urls": attr.string_dict(default = {
            "fedora": "https://kojipkgs.fedoraproject.org/packages",
            "updates": "https://kojipkgs.fedoraproject.org/packages",
        }),
        "baseroot": attr.label(allow_single_file = [".tar"]),
        "dnf_conf": attr.label(
            default = "//:dnf/dnf.conf",
            allow_single_file = True,
        ),
        "repos": attr.label_list(
            default = ["//:repos"],
            allow_files = [".repo"],
        ),
        "_resolve_script": attr.label(
            default = ":dnf_resolve.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _dnf_lockfile_update_impl(ctx):
    out = ctx.actions.declare_file("{name}.sh".format(name = ctx.label.name))
    cmd = """#!/usr/bin/env bash

        set -eu
        install -m u=rw,go=r {lock} "$BUILD_WORKSPACE_DIRECTORY"/{dst}
    """.format(
        lock = shell.quote(ctx.file.lock.short_path),
        dst = shell.quote(paths.join(ctx.label.package, ctx.attr.dst)),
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
        "lock": attr.label(allow_single_file = [".lock.json"], mandatory = True),
        "dst": attr.string(mandatory = True),
    },
)

def _rpms_lockfile_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    out = ctx.actions.declare_file("{name}.json".format(name = ctx.label.name))
    rpms = ctx.attr.rpms[RpmsInfo]

    ctx.actions.run(
        mnemonic = "MkosiDnfLockfile",
        executable = tc.sandbox,
        arguments = [
            "bash",
            "-c",
            "yq -o json 'sort_keys(..)' \"$1\" > \"$2\"",
            ctx.label.name,
            rpms.lock.path,
            out.path,
        ],
        outputs = [out],
        inputs = [rpms.lock],
        tools = tc.files,
    )

    return [DefaultInfo(files = depset([out]))]

rpms_lockfile = rule(
    implementation = _rpms_lockfile_impl,
    attrs = {
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _locked_rpms_impl(name, visibility, **kwargs):
    tags = kwargs.pop("tags", None) or []
    rpms = kwargs.pop("rpms")
    dnf_lockfile(
        name = name,
        tags = tags + ["manual"],
        **kwargs
    )
    dnf_lockfile_update(
        name = name + ".update",
        visibility = visibility,
        lock = ":" + name,
        dst = name + ".json",
        tags = tags + ["manual"],
    )
    rpms_lockfile(
        name = name + "-rpms",
        visibility = visibility,
        rpms = rpms,
        tags = tags,
    )
    diff_test(
        name = name + ".test",
        size = "small",
        file1 = ":" + name + "-rpms",
        file2 = ":" + name,
        failure_message = "Lockfile content has drifted!",
        # Exclude with `--test_tag_filters=-lockfile`
        tags = tags + ["local", "lockfile"],
    )

locked_rpms = macro(
    implementation = _locked_rpms_impl,
    inherit_attrs = dnf_lockfile,
    attrs = {
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
    },
)
