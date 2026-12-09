"""Dev server to serve system updates"""

load("@bazel_lib//lib:copy_to_directory.bzl", "copy_to_directory")
load("@rules_python//python:py_binary.bzl", "py_binary")
load("//:providers.bzl", "ImageInfo", "SysextInfo")
load(":misc.bzl", "wrapper")

_SERVER_SRC = Label("//internal:sysupdate.py")

def _sysupdate_server_impl(name, images, sysexts, visibility):
    partitions = name + "_partitions"
    native.filegroup(
        name = partitions,
        srcs = images,
        output_group = "partitions",
    )
    ukis = name + "_ukis"
    native.filegroup(
        name = ukis,
        srcs = images,
        output_group = "ukis",
    )

    # Use manual paths instead of ["**"] due to bazel-contrib/bazel-lib#1293
    root_paths = []
    for image in images + sysexts:
        if image.package:
            root_paths.extend([image.package, "{}/{}".format(image.package, image.name)])
        else:
            root_paths.append(image.name)
    staging = name + "_staging"
    copy_to_directory(
        name = staging,
        srcs = [":" + partitions, ":" + ukis] + sysexts,
        root_paths = root_paths,
    )

    shasums = name + "_sha256sums"
    native.genrule(
        name = shasums,
        srcs = [":" + staging],
        outs = [name + ".SHA256SUMS"],
        cmd = """
            shopt -s nullglob
            cd "$<"
            files=(./*)
            if (( $${#files[@]} )); then
                "$$OLDPWD"/$(COREUTILS_BIN) sha256sum "$${files[@]}"
            fi > "$$OLDPWD/$@"
        """,
        toolchains = ["@bazel_lib//lib:coreutils_toolchain_type"],
    )

    py_binary(name = name + "_bin", srcs = [_SERVER_SRC], main = _SERVER_SRC)

    # Bake in the internal arguments, so server can run in tests
    wrapper(
        name = name,
        binary = name + "_bin",
        arguments = ["$(rootpaths :{})".format(n) for n in [staging, shasums]],
        data = [":" + n for n in [staging, shasums]],
        visibility = visibility,
    )

sysupdate_server = macro(
    implementation = _sysupdate_server_impl,
    doc = "A simple local server to host sysupdate transfers.",
    attrs = {
        "images": attr.label_list(
            providers = [ImageInfo],
            # necessary for the root_paths workaround above
            configurable = False,
            doc = "Image files to host.",
        ),
        "sysexts": attr.label_list(
            providers = [SysextInfo],
            configurable = False,
            doc = "Sysext files to host.",
        ),
    },
)
