"""Rules for managing DNF packages"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")
load("@bazel_skylib//rules:diff_test.bzl", "diff_test")
load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":misc.bzl", "ArchInfo", "rpm_arch")

def _per_arch_impl(settings, attr):
    if not attr.architectures:
        return {"native": {
            "//command_line_option:platforms": settings["//command_line_option:platforms"],
        }}

    platforms = {
        arch: str(Label("//platforms:{arch}-linux".format(arch = arch)))
        for arch in attr.architectures
    }

    return {
        arch: {"//command_line_option:platforms": [platform]}
        for arch, platform in platforms.items()
    }

_per_arch = transition(
    implementation = _per_arch_impl,
    inputs = ["//command_line_option:platforms"],
    outputs = ["//command_line_option:platforms"],
)

def _dnf_lockfile_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    repo_dirs = set([paths.dirname(r.path) for r in ctx.files.repos])

    if not ctx.split_attr.baseroot:
        archs = set(ctx.attr.architectures or [ctx.attr._arch[ArchInfo].name])
        arch_baseroots = {arch: None for arch in archs}
    else:
        arch_baseroots = {
            baseroot[RootInfo].arch: baseroot
            for baseroot in ctx.split_attr.baseroot.values()
        }

    args = ctx.actions.args()
    args.add_all(ctx.attr.pkgs)
    inputs = [ctx.file._resolve_script, ctx.file.dnf_conf] + ctx.files.repos
    args.add("--config", ctx.file.dnf_conf)
    args.add_all(list(repo_dirs), before_each = "--repos")
    if ctx.attr.koji_urls:
        koji_urls = ctx.actions.declare_file("{name}-koji.json".format(name = ctx.label.name))
        ctx.actions.write(koji_urls, json.encode(ctx.attr.koji_urls))
        inputs.append(koji_urls)
        args.add("--koji-urls", koji_urls)

    arch_manifests = {}
    for arch, baseroot in arch_baseroots.items():
        out = ctx.actions.declare_file(
            "{name}-{arch}.yaml".format(name = ctx.label.name, arch = arch),
        )
        arch_manifests[arch] = out

        arch_args = ctx.actions.args()
        arch_inputs = []
        arch_args.add("--out", out)
        arch_args.add("--arch", rpm_arch(arch))

        if baseroot:
            # TODO: Build only the rpmdb from the root for overlays
            # rpm --justdb --install --root="$db" --nodeps --noscripts <rpms>
            [tar] = baseroot[DefaultInfo].files.to_list()
            arch_inputs.append(tar)
            arch_args.add("--baseroot", tar)

        ctx.actions.run(
            mnemonic = "MkosiDnfResolve",
            executable = tc.sandbox,
            arguments = [ctx.file._resolve_script.path, args, arch_args],
            outputs = [out],
            inputs = inputs + arch_inputs,
            tools = tc.files,
            # See rpm-software-management/dnf5#2846
            env = {"DNF_VAR_releasever": ctx.attr.release},
            execution_requirements = tc.execution_requirements | {
                "no-cache": "",
                "requires-network": "",
            },
        )

    out = ctx.actions.declare_file("{name}.json".format(name = ctx.label.name))
    merge_args = ctx.actions.args()
    merge_args.add("--out", out)
    merge_args.add("--config", ctx.file.dnf_conf)
    merge_args.add_all(list(repo_dirs), before_each = "--repos")
    merge_args.add_all(arch_manifests.values())
    merge_args.add_all(sorted([rpm_arch(a) for a in arch_manifests]), before_each = "--arch")
    merge_inputs = [ctx.file._merge_script, ctx.file.dnf_conf] + ctx.files.repos + list(arch_manifests.values())

    metadata = ctx.actions.declare_file("{name}-meta.json".format(name = ctx.label.name))
    ctx.actions.write(metadata, json.encode({"pkgs": ctx.attr.pkgs, "release": ctx.attr.release}))
    merge_inputs.append(metadata)
    merge_args.add("--metadata", metadata)

    ctx.actions.run(
        mnemonic = "MkosiDnfMerge",
        executable = tc.sandbox,
        arguments = [ctx.file._merge_script.path, merge_args],
        outputs = [out],
        inputs = merge_inputs,
        tools = tc.files,
        execution_requirements = tc.execution_requirements,
    )

    return [DefaultInfo(files = depset([out]))]

_dnf_lockfile = rule(
    implementation = _dnf_lockfile_impl,
    attrs = {
        "pkgs": attr.string_list(
            allow_empty = False,
            doc = "Packages to install, as passed to `dnf manifest new`.",
        ),
        "release": attr.string(default = "45", doc = "The release version, as passed to the DNF `releasever` variable."),
        # Repo id -> package root of the Koji instance that archives the repo's
        # builds. Fetches fall back to it when the mirrors no longer carry a
        # locked package.
        "koji_urls": attr.string_dict(
            default = {
                "fedora": "https://kojipkgs.fedoraproject.org/packages",
                "updates": "https://kojipkgs.fedoraproject.org/packages",
            },
            doc = "Base URLs to generate Koji archives for each configured repo. Used to fetch packages that have expired from mirrors.",
        ),
        "baseroot": attr.label(
            allow_files = [".tar"],
            providers = [RootInfo],
            cfg = _per_arch,
            doc = "Base filesystem in which to run `dnf manifest new`, used when building sysexts.",
        ),
        "dnf_conf": attr.label(
            default = "//:dnf/dnf.conf",
            allow_single_file = True,
            doc = "DNF configuration, as passed to `--config`",
        ),
        "repos": attr.label_list(
            default = ["//:repos"],
            allow_files = [".repo"],
            doc = "Repository files to add to the DNF `reposdir` option.",
        ),
        "architectures": attr.string_list(
            doc = "Which architectures to lock packages for (default: target platform).",
        ),
        "_arch": attr.label(default = "//internal:arch", providers = [ArchInfo]),
        "_resolve_script": attr.label(
            default = ":dnf_resolve.sh",
            allow_single_file = [".sh"],
        ),
        "_merge_script": attr.label(
            default = ":dnf_merge.sh",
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

_dnf_lockfile_update = rule(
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
        execution_requirements = tc.execution_requirements,
    )

    return [DefaultInfo(files = depset([out]))]

_rpms_lockfile = rule(
    implementation = _rpms_lockfile_impl,
    attrs = {
        "rpms": attr.label(providers = [RpmsInfo]),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _locked_rpms_impl(name, visibility, **kwargs):
    tags = kwargs.pop("tags", None) or []
    rpms = kwargs.pop("rpms")
    _dnf_lockfile(
        name = name,
        tags = tags + ["manual"],
        **kwargs
    )
    _dnf_lockfile_update(
        name = name + ".update",
        visibility = visibility,
        lock = ":" + name,
        dst = name + ".json",
        tags = tags + ["manual"],
    )
    _rpms_lockfile(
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
    doc = "Generate a lockfile for a set of RPMs, as well as utility targets to update and test staleness.",
    inherit_attrs = _dnf_lockfile,
    attrs = {
        "rpms": attr.label(
            providers = [RpmsInfo],
            doc = "The repository generated from this target's checked-in lockfile, to detect drift.",
        ),
    },
)

def _dnf_install_impl(ctx):
    """Install packages from DNF into an installroot.

    Install without running scripts or filetriggers. This gives us a clean
    partial root when building sysexts.
    """

    # If we need the base root (e.g. to run scripts), we could do one of:
    # - query the RPMDB for installed files in the base & overlay packages
    # - output a file content manfiest (path/checksum) from the base, and compare
    # - use overlayfs when installing (like mkosi)
    # FWIW, mkosi just discards everything from the overlay that is also present
    # in the base.
    tc = ctx.toolchains["//toolchain:mkosi"]
    rpms = ctx.attr.rpms[DefaultInfo].files
    keys = ctx.attr.rpms[RpmsInfo].keys

    # Produce a tar file, because Bazel doesn't tolerate dangling symlinks in a directory
    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add("--out", out)
    args.add_all(keys, before_each = "--key")
    args.add_all(rpms)
    ctx.actions.run(
        mnemonic = "MkosiDnfInstall",
        executable = tc.sandbox,
        arguments = [ctx.file._install_script.path, args],
        outputs = [out],
        inputs = depset([ctx.file._install_script], transitive = [keys, rpms]),
        tools = tc.files,
        execution_requirements = tc.execution_requirements,
    )
    return [DefaultInfo(files = depset([out]))]

dnf_install = rule(
    implementation = _dnf_install_impl,
    doc = "Install a collection of RPMs into an empty installroot.",
    attrs = {
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo], mandatory = True),
        "_install_script": attr.label(
            default = ":dnf_install.sh",
            allow_single_file = [".sh"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)
