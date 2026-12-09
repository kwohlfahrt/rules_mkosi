"""A module extension for caching .rpms locally."""

load("//:providers.bzl", "RpmsInfo")

def _dnf_rpms_impl(ctx):
    return [
        DefaultInfo(files = depset(ctx.files.rpms)),
        RpmsInfo(lock = ctx.file.lock, keys = depset(ctx.files.keys)),
    ]

dnf_rpms = rule(
    implementation = _dnf_rpms_impl,
    attrs = {
        "rpms": attr.label_list(allow_files = [".rpm"]),
        "keys": attr.label_list(allow_files = [".asc"]),
        "lock": attr.label(allow_single_file = ["lock.json"]),
    },
)

def _resolve_mirrors(module_ctx, metalink, baseurl, architectures):
    yq = module_ctx.which("yq")
    baseurls = {}
    for arch in architectures:
        if arch == "noarch":
            continue

        if metalink != None:
            metaurl = metalink.replace("$arch", arch)
            module_ctx.download(metaurl, arch + "_metalink.xml")
            cmd = """
                .metalink.files.file.resources.url[]
                | select(.+@protocol == \"https\")
                | .+content | sub("repodata/repomd\\.xml$", "")
            """
            links = module_ctx.execute([yq, "-p", "xml", cmd, arch + "_metalink.xml"])
            baseurls.setdefault(arch, []).extend(
                [link for link in links.stdout.split("\n") if link.strip()],
            )

        if baseurl != None:
            baseurls.setdefault(arch, []).append(baseurl.replace("$arch", arch).rstrip("/") + "/")

    baseurls["noarch"] = baseurls.values()[0]
    return baseurls

def _locations(pkg, version, architecture, mirrors, koji):
    repo = pkg["repo_id"]
    package = pkg["name"]
    location = pkg.get("location", None)
    srpm = pkg.get("srpm", None)
    archive = koji.get(repo, None)

    if location != None:
        base = location
    else:
        base = "Packages/{char}/{name}-{version}.{arch}.rpm".format(
            char = package[0].lower(),
            name = package,
            version = version,
            arch = architecture,
        )
    mirror_id = "{repo}_{arch}".format(repo = repo, arch = architecture)
    urls = [mirror + base for mirror in mirrors[mirror_id]]

    # Koji keeps every build indefinitely, unlike the mirrors, which drop
    # packages once they are superseded by an update. Signed copies are filed
    # under the short ID of the signing key.
    if archive and srpm:
        src_name, src_version, src_release = srpm.removesuffix(".src").rsplit("-", 2)
        for fingerprint in archive.fingerprints:
            urls.append("/".join([
                archive.url.rstrip("/"),
                src_name,
                src_version,
                src_release,
                "data",
                "signed",
                fingerprint.lower()[-8:],
                architecture,
                "{name}-{version}.{arch}.rpm".format(
                    name = package,
                    version = version,
                    arch = architecture,
                ),
            ]))
    urls = [url.replace("^", "%5E") for url in urls]
    return urls

def _dnf_repo_impl(repository_ctx):
    mirrors = repository_ctx.attr.mirrors
    manifest = json.decode(repository_ctx.read(repository_ctx.attr.lockfile))

    lines = [
        'load("{label}", "dnf_rpms")'.format(label = str(Label("//internal:dnf_repo.bzl"))),
        'package(default_visibility = ["//visibility:public"])',
    ]
    repository_ctx.file("lock.json", json.encode(manifest))
    lines.append('exports_files(["lock.json"])')

    koji = {}
    for repo in manifest["data"]["repositories"]:
        if "koji_url" not in repo:
            continue
        fingerprints = [
            fingerprint
            for key in repo.get("gpgkeys", [])
            for fingerprint in key["fingerprints"]
        ]
        koji[repo["id"]] = struct(url = repo["koji_url"], fingerprints = fingerprints)

    fetches = []

    keys = []
    for repo in manifest["data"]["repositories"]:
        for i, key in enumerate(repo.get("gpgkeys", [])):
            path = "keys/{repo}-{i}.asc".format(repo = repo["id"], i = i)
            fetches.append(repository_ctx.download(
                url = key["url"],
                output = path,
                sha256 = key["sha256"],
                block = False,
            ))
            keys.append(path)

    package_versions = {}
    for arch, pkgs in manifest["data"]["packages"].items():
        for pkg in pkgs:
            # Strip leading epoch
            version = pkg["evr"].split(":", maxsplit = 1)[-1]
            fetches.append(repository_ctx.download(
                url = _locations(
                    pkg,
                    version,
                    arch,
                    mirrors,
                    koji,
                ),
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

    lines.append('dnf_rpms(name = "rpms", rpms = [{rpms}], keys = [{keys}], lock = "lock.json")'.format(
        rpms = ", ".join(['":{pkg}.rpm"'.format(pkg = pkg) for pkg in package_versions]),
        keys = ", ".join(['"{path}"'.format(path = path) for path in keys]),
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
                arch_mirrors = _resolve_mirrors(
                    module_ctx,
                    metalink = repo.get("metalink", None),
                    baseurl = repo.get("baseurl", None),
                    architectures = architectures,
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
        "lock": tag_class(
            doc = "Build a repository with RPMs pinned in a lockfile.",
            attrs = {
                "name": attr.string(),
                "lockfile": attr.label(
                    allow_single_file = [".lock.json"],
                    doc = "The lockfile to read, should be checked-in.",
                ),
            },
        ),
    },
)
