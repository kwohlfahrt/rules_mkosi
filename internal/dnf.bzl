"""Rules for managing DNF packages"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "DnfLockInfo", "DnfRootInfo")

def dnf_install(ctx, out, *, pkgs, rpms, release, config, baseroot = None):
    """Install packages from DNF into an installroot."""
    args = ctx.actions.args()
    args.add_all(rpms)
    inputs = rpms[:]
    cmds = ["""
        set -eu

        repo=$(mktemp -d)
        for rpm in "$@"; do ln -s "$PWD"/"$rpm" "$repo"/; done
        createrepo --quiet "$repo"

        root=$(mktemp -d)
    """]

    if baseroot != None:
        inputs.append(baseroot.root)
        cmds.append('tar -xf {baseroot} -C "$root"'.format(baseroot = shell.quote(baseroot.root.path)))

    inputs.append(config)
    cmds.append("""
        dnf install --assumeyes --installroot="$root" --setopt=install_weak_deps=False --config={conf} \
            --repofrompath=lock,"$repo" --repo=lock --setopt=lock.gpgcheck=0 \
             {pkgs}

        tar -cf {out} -C "$root" .
    """.format(
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        conf = config.path,
        out = shell.quote(out.path),
    ))
    ctx.actions.run_shell(
        mnemonic = "DnfInstall",
        outputs = [out],
        inputs = inputs,
        command = "\n".join(cmds),
        env = {"DNF_VAR_releasever": release},
        arguments = [args],
        use_default_shell_env = False,
    )

def dnf_resolve(ctx, lock, meta, *, pkgs, release, config, repos, baseroot = None):
    """Resolve DNF packages."""
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    inputs = []
    cmds = ["""
        set -eu

        manifest=$(mktemp)
        root=$(mktemp -d)
        echo {metadata} | yq --prettyPrint -o json > {meta}
    """.format(
        metadata = shell.quote(json.encode({"pkgs": pkgs, "release": release})),
        meta = shell.quote(meta.path),
    )]

    if baseroot != None:
        inputs.append(baseroot.root)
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

    cmds.append('yq -o json < "$manifest" > {lock}'.format(lock = shell.quote(lock.path)))
    ctx.actions.run_shell(
        mnemonic = "DnfResolve",
        outputs = [lock, meta],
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
    name = ctx.label.name.removesuffix(".lock")
    lock = ctx.actions.declare_file("{name}.lock.json".format(name = name))
    meta = ctx.actions.declare_file("{name}.meta.json".format(name = name))
    if ctx.attr.baseroot != None:
        baseroot = ctx.attr.baseroot[DnfRootInfo]
    else:
        baseroot = None
    dnf_resolve(
        ctx,
        lock,
        meta,
        pkgs = ctx.attr.pkgs,
        release = ctx.attr.release,
        config = ctx.file._dnf_conf,
        repos = ctx.files._repos,
        baseroot = baseroot,
    )
    return [
        DefaultInfo(files = depset([lock, meta])),
        DnfLockInfo(lock = lock, meta = meta),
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
    lock = ctx.attr.lock[DnfLockInfo]
    out = ctx.actions.declare_file("{name}.sh".format(name = ctx.label.name))
    cmd = """#!/usr/bin/env bash

        set -eu
        install -m u=rw,go=r {lock} "$BUILD_WORKSPACE_DIRECTORY"/{dst}.lock.json
        install -m u=rw,go=r {meta} "$BUILD_WORKSPACE_DIRECTORY"/{dst}.meta.json
    """.format(
        lock = shell.quote(lock.lock.short_path),
        meta = shell.quote(lock.meta.short_path),
        dst = shell.quote(paths.join(ctx.label.package, ctx.attr.dst)),
    )
    ctx.actions.write(content = cmd, output = out, is_executable = True)
    return [DefaultInfo(
        executable = out,
        runfiles = ctx.runfiles(files = [lock.lock, lock.meta]),
    )]

dnf_lockfile_update = rule(
    implementation = _dnf_lockfile_update_impl,
    executable = True,
    attrs = {
        "lock": attr.label(providers = [DnfLockInfo], mandatory = True),
        "dst": attr.string(mandatory = True),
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

    lines = ['package(default_visibility = ["//visibility:public"])']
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
        lines.append('filegroup(name = "{pkg}", srcs = {srcs}, visibility = ["//visibility:public"])'.format(
            pkg = pkg,
            srcs = srcs,
        ))
    lines.append('filegroup(name = "all", srcs = [{srcs}])'.format(
        srcs = ", ".join(['":{pkg}"'.format(pkg = pkg) for pkg in package_versions]),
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
