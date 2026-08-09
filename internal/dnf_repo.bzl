"""A module extension for caching .rpms locally."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "DnfLockInfo")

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
        'load("{label}", "dnf_rpms")'.format(label = str(Label("//internal:dnf_repo.bzl"))),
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
