"""Rules for managing DNF packages"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "DnfLockInfo", "DnfRootInfo")

def dnf_install(ctx, out, *, pkgs, release, rpms, lock):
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

    inputs = rpms + [lock.inputs]
    cmd = """
        set -eu
        shopt -s nullglob

        normalize() {{
            yq -o json '(.pkgs |= (sort | unique)) | sort_keys(..)'
        }}

        if ! diff -u --label lockfile --label requested \\
            <(normalize < {inputs}) <(normalize <<< "$REQUESTED")
        then
            echo "ERROR: lockfile is stale!" >&2
            exit 1
        fi

        root=$(mktemp -d)
        rpm --install --root="$root" --nodeps --noorder --noscripts "$@"

        [[ -e "$root"/usr/sbin ]] || ln -s bin "$root"/usr/sbin
        for modules_dir in "$root"/usr/lib/modules/*; do
            chroot "$root" depmod $(basename "$modules_dir")
        done

        tar -cf {out} -C "$root" .
    """.format(
        inputs = shell.quote(lock.inputs.path),
        out = shell.quote(out.path),
    )

    args = ctx.actions.args()
    args.add_all(rpms)
    ctx.actions.run_shell(
        mnemonic = "DnfInstall",
        outputs = [out],
        inputs = inputs,
        command = cmd,
        env = {"REQUESTED": json.encode({"pkgs": pkgs, "release": release})},
        arguments = [args],
        use_default_shell_env = False,
    )

def dnf_resolve(ctx, out, *, pkgs, release, config, repos, baseroot = None):
    """Resolve DNF packages."""
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    inputs = []
    cmds = ["""
        set -eu

        manifest=$(mktemp)
        root=$(mktemp -d)
    """]

    if baseroot != None:
        if release != baseroot.release:
            fail("Requested release ({release}) does not match base release ({base_release})".format(
                release = release,
                base_release = baseroot.release,
            ))
        inputs.append(baseroot.root)

        # TODO: Build only the rpmdb from the root for overlays
        # rpm --justdb --install --root="$db" --nodeps --noscripts <rpms>
        cmds.append('tar -xf {baseroot} -C "$root"'.format(
            baseroot = shell.quote(baseroot.root.path),
        ))

    inputs.extend(repos)
    inputs.append(config)
    cmds.append("""
        dnf manifest new --installroot="$root" --use-system --manifest="$manifest" \
            --config={conf} --setopt=reposdir={repos} --setopt=install_weak_deps=False \
             {pkgs}
    """.format(
        release = release,
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        conf = config.path,
        repos = ",".join([shell.quote(p) for p in repo_dirs]),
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
        echo {metadata} > "$meta"
        meta=$meta yq --prettyPrint -o json '.inputs = load(strenv(meta))' < "$manifest" > {out}
    """.format(
        metadata = shell.quote(json.encode({"pkgs": pkgs, "release": release})),
        out = shell.quote(out.path),
    ))

    ctx.actions.run_shell(
        mnemonic = "DnfResolve",
        outputs = [out],
        inputs = inputs,
        command = "\n".join(cmds),
        # See rpm-software-management/dnf5#2846
        env = {"DNF_VAR_releasever": release},
        use_default_shell_env = False,
        execution_requirements = {
            "no-cache": "",
            "requires-network": "",
        },
    )

def _dnf_lockfile_impl(ctx):
    out = ctx.actions.declare_file("{name}.json".format(name = ctx.label.name))
    if ctx.attr.baseroot != None:
        baseroot = ctx.attr.baseroot[DnfRootInfo]
    else:
        baseroot = None
    dnf_resolve(
        ctx,
        out,
        pkgs = ctx.attr.pkgs,
        release = ctx.attr.release,
        config = ctx.file._dnf_conf,
        repos = ctx.files._repos,
        baseroot = baseroot,
    )
    return [
        DefaultInfo(files = depset([out])),
    ]

dnf_lockfile = rule(
    implementation = _dnf_lockfile_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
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
    exec_compatible_with = ["//:dnf"],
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

def _dnf_rpms_impl(ctx):
    manifest = ctx.actions.declare_file("{name}.manifest.json".format(name = ctx.label.name))
    inputs = ctx.actions.declare_file("{name}.inputs.json".format(name = ctx.label.name))
    cmd = """
        yq '.inputs' < {lock} > {inputs}
        yq 'del(.inputs)' < {lock} > {manifest}
    """.format(
        lock = shell.quote(ctx.file.lock.path),
        manifest = shell.quote(manifest.path),
        inputs = shell.quote(inputs.path),
    )
    ctx.actions.run_shell(
        mnemonic = "DnfLockInfo",
        outputs = [manifest, inputs],
        inputs = [ctx.file.lock],
        command = cmd,
        use_default_shell_env = False,
    )

    return [
        DefaultInfo(files = depset(ctx.files.rpms)),
        DnfLockInfo(manifest = manifest, inputs = inputs),
    ]

dnf_rpms = rule(
    implementation = _dnf_rpms_impl,
    attrs = {
        "rpms": attr.label_list(allow_files = [".rpm"]),
        "lock": attr.label(allow_single_file = ["lock.json"]),
    },
)

def _resolve_metalink(module_ctx, metalink, architectures):
    yq = module_ctx.which("yq")
    baseurls = {}
    for arch in architectures:
        if arch == "noarch":
            continue

        metaurl = metalink.replace("$arch", arch)
        module_ctx.download(metaurl, arch + "_metalink.xml")
        cmd = """
            .metalink.files.file.resources.url[]
            | select(.+@protocol == \"https\")
            | .+content | sub("repodata/repomd\\.xml$", "")
        """
        links = module_ctx.execute([yq, "-p", "xml", cmd, arch + "_metalink.xml"])
        baseurls[arch] = [link for link in links.stdout.split("\n") if link.strip()]

    baseurls["noarch"] = baseurls.values()[0]
    return baseurls

def _locations(repo, package, version, architecture, mirrors):
    # TODO: Resolve at lockfile creation time
    base = "Packages/{char}/{name}-{version}.{arch}.rpm".format(
        char = package[0].lower(),
        name = package,
        version = version,
        arch = architecture,
    )
    mirror_id = "{repo}_{arch}".format(repo = repo, arch = architecture)
    return [mirror + base for mirror in mirrors[mirror_id]]

def _dnf_repo_impl(repository_ctx):
    mirrors = repository_ctx.attr.mirrors
    manifest = json.decode(repository_ctx.read(repository_ctx.attr.lockfile))

    lines = [
        'load("{label}", "dnf_rpms")'.format(label = str(Label("//internal:dnf.bzl"))),
        'package(default_visibility = ["//visibility:public"])',
    ]
    repository_ctx.file("lock.json", json.encode(manifest))
    lines.append('exports_files(["lock.json"])')

    fetches = []
    package_versions = {}
    for arch, pkgs in manifest["data"]["packages"].items():
        for pkg in pkgs:
            # Strip leading epoch
            version = pkg["evr"].split(":", maxsplit = 1)[-1]
            fetches.append(repository_ctx.download(
                url = _locations(pkg["repo_id"], pkg["name"], version, arch, mirrors),
                output = "{arch}/{pkg}-{version}.{arch}.rpm".format(
                    arch = arch,
                    pkg = pkg["name"],
                    version = version,
                ),
                sha256 = pkg["checksum"].removeprefix("sha256:"),
                block = False,
            ))
            package_versions.setdefault(pkg["name"], []).append((version, arch))

    for pkg, versions in package_versions.items():
        if all([arch == "noarch" for _, arch in versions]):
            [(version, arch)] = versions
            srcs = '["{arch}/{pkg}-{version}.{arch}.rpm"]'.format(
                pkg = pkg,
                arch = "noarch",
                version = version,
            )
        else:
            selects = []
            for version, arch in versions:
                selects.append(
                    '"@platforms//cpu:{arch}": ["{arch}/{pkg}-{version}.{arch}.rpm"]'.format(
                        pkg = pkg,
                        arch = arch,
                        version = version,
                    ),
                )
            srcs = "select({{{select}}})".format(select = ", ".join(selects))
        lines.append('filegroup(name = "{pkg}.rpm", srcs = {srcs}, visibility = ["//visibility:public"])'.format(
            pkg = pkg,
            srcs = srcs,
        ))

    lines.append('dnf_rpms(name = "rpms", rpms = [{rpms}], lock = "lock.json")'.format(
        rpms = ", ".join(['":{pkg}.rpm"'.format(pkg = pkg) for pkg in package_versions]),
    ))

    for fetch in fetches:
        fetch.wait()

    repository_ctx.file("BUILD.bazel", "\n".join(lines) + "\n")

_dnf_repo = repository_rule(
    implementation = _dnf_repo_impl,
    attrs = {
        "lockfile": attr.label(allow_single_file = [".lock.json"]),
        "mirrors": attr.string_list_dict(),
    },
)

def _dnf_impl(module_ctx):
    for mod in module_ctx.modules:
        for lock in mod.tags.lock:
            manifest = json.decode(module_ctx.read(lock.lockfile))
            architectures = manifest["data"]["packages"].keys()

            mirrors = {}
            for repo in manifest["data"]["repositories"]:
                arch_mirrors = _resolve_metalink(
                    module_ctx,
                    repo["metalink"],
                    architectures,
                )
                for arch, arch_mirrors in arch_mirrors.items():
                    mirrors["{repo}_{arch}".format(repo = repo["id"], arch = arch)] = arch_mirrors

            _dnf_repo(
                name = lock.name,
                lockfile = lock.lockfile,
                mirrors = mirrors,
            )

    return module_ctx.extension_metadata(reproducible = True)

dnf = module_extension(
    implementation = _dnf_impl,
    tag_classes = {
        "lock": tag_class(attrs = {
            "name": attr.string(),
            "lockfile": attr.label(allow_single_file = [".lock.json"]),
        }),
    },
)
