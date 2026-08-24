"""Rules for managing DNF packages"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")
load("@bazel_skylib//rules:diff_test.bzl", "diff_test")
load("//:providers.bzl", "RpmsInfo")

def dnf_install(ctx, out, *, rpms):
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
    cmd = """
        set -eu
        shopt -s nullglob

        root=$(mktemp -d)
        rpm --install --root="$root" --nodeps --noorder --noscripts "$@"

        [[ -e "$root"/usr/sbin ]] || ln -s bin "$root"/usr/sbin
        for modules_dir in "$root"/usr/lib/modules/*; do
            chroot "$root" depmod $(basename "$modules_dir")
        done

        tar -cf {out} -C "$root" .
    """.format(out = shell.quote(out.path))

    args = ctx.actions.args()
    args.add_all(rpms)
    ctx.actions.run(
        mnemonic = "MkosiDnfInstall",
        executable = tc.sandbox,
        arguments = ["bash", "-c", cmd, ctx.label.name, args],
        outputs = [out],
        inputs = rpms,
        tools = tc.files,
    )

def dnf_resolve(ctx, out, *, pkgs, release, config, repos, signing_keys = {}, baseroot = None):
    """Resolve DNF packages."""
    tc = ctx.toolchains["//toolchain:mkosi"]
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    inputs = []
    cmds = ["""
        set -eu

        manifest=$(mktemp)
        root=$(mktemp -d)
    """]

    if baseroot != None:
        inputs.append(baseroot)

        # TODO: Build only the rpmdb from the root for overlays
        # rpm --justdb --install --root="$db" --nodeps --noscripts <rpms>
        cmds.append('tar -xf {baseroot} -C "$root"'.format(
            baseroot = shell.quote(baseroot.path),
        ))

    inputs.extend(repos)
    inputs.append(config)
    cmds.append("""
        dnf manifest new --installroot="$root" --use-system --manifest="$manifest" \\
            --config={conf} --setopt=reposdir={repos} {pkgs}
    """.format(
        release = release,
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        conf = shell.quote(config.path),
        repos = ",".join([shell.quote(p) for p in repo_dirs]),
    ))

    # The manifest format supports an srpm field, but `dnf manifest new` does
    # not emit it; resolve it here so fetches can fall back to Koji, which
    # keeps packages that have been garbage-collected from the mirrors.
    cmds.append("""
        readarray -t nevras < <(
            yq '.data.packages | to_entries[] | .key as $arch | .value[] | .name + "-" + .evr + "." + $arch' < "$manifest"
        )
        srpms=$(mktemp)
        dnf repoquery --installroot="$root" --config={conf} --setopt=reposdir={repos} \\
            --queryformat '"%{{name}}": "%{{sourcerpm}}"\\n' "${{nevras[@]}}" > "$srpms"
        srpms=$srpms yq -i 'load(strenv(srpms)) as $srpms | .data.packages[][] |= (
            .name as $n | .srpm = ($srpms.[$n] | sub("\\.rpm$", ""))
        )' "$manifest"
    """.format(
        conf = shell.quote(config.path),
        repos = ",".join([shell.quote(p) for p in repo_dirs]),
    ))

    # Record each repository's signing key, so fetches can locate the signed
    # copies on Koji.
    if signing_keys:
        cmds.append("""
            keys={keys} yq -i 'env(keys) as $keys | .data.repositories[] |= (
                .id as $id | .signing_key = ($keys.[$id] // "")
            )' "$manifest"
        """.format(
            keys = shell.quote(json.encode(signing_keys)),
        ))

    if baseroot != None:
        cmds.append("""
            readarray -t overlap < <(
                comm -12 \\
                    <(rpm -qa --root "$root" --qf '%{NAME}\n' | sort -u) \\
                    <(yq '.data.packages[][].name' < "$manifest" | sort -u)
            )

            if [[ "${#overlap[@]}" -gt 0 ]]; then
                echo "ERROR: would overwrite packages in baseroot:" "${overlap[@]}" >&2
                exit 1
            fi
        """)

    cmds.append("""
        meta=$(mktemp)
        confhash=$(sha256sum -b {conf} | cut -d' ' -f1)
        repohashes=$(mktemp)
        find {repos} -type f -name "*.repo" | xargs sha256sum -b | cut -d' ' -f1 > "$repohashes"
        echo {metadata} \\
            | confhash=$confhash repohashes=$repohashes yq '. + {{
                "conf": strenv(confhash),
                "repos": (load_str(strenv(repohashes)) | split("\\n") | filter(. != ""))
              }}' > "$meta"
        meta=$meta yq --prettyPrint -o json '.inputs = load(strenv(meta)) | sort_keys(..)' < "$manifest" > {out}
    """.format(
        conf = shell.quote(config.path),
        metadata = shell.quote(json.encode({"pkgs": pkgs, "release": release})),
        repos = " ".join([shell.quote(p) for p in repo_dirs]),
        out = shell.quote(out.path),
    ))

    ctx.actions.run(
        mnemonic = "MkosiDnfResolve",
        executable = tc.sandbox,
        arguments = ["bash", "-c", "\n".join(cmds)],
        outputs = [out],
        inputs = inputs,
        tools = tc.files,
        # See rpm-software-management/dnf5#2846
        env = {"DNF_VAR_releasever": release},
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
        signing_keys = ctx.attr.signing_keys,
        baseroot = ctx.file.baseroot,
    )
    return [
        DefaultInfo(files = depset([out])),
    ]

dnf_lockfile = rule(
    implementation = _dnf_lockfile_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
        # Repo id -> key fingerprint, used to generate Koji URLs. Must match the
        # release; see https://fedoraproject.org/security for the current keys.
        "signing_keys": attr.string_dict(default = {
            "fedora": "36F612DCF27F7D1A48A835E4DBFCF71C6D9F90A6",
            "updates": "36F612DCF27F7D1A48A835E4DBFCF71C6D9F90A6",
        }),
        "baseroot": attr.label(allow_single_file = [".tar"]),
        "_dnf_conf": attr.label(
            default = "dnf/dnf.conf",
            allow_single_file = True,
        ),
        "_repos": attr.label(
            default = ":repos",
            allow_files = [".repo"],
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
        tags = tags + ["local"],
    )

locked_rpms = macro(
    implementation = _locked_rpms_impl,
    inherit_attrs = dnf_lockfile,
    attrs = {
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
    },
)
