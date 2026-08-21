"""Rules for finalizing and building an image."""

load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")

def _dnf_root_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]

    # Produce a tar file, because Bazel doesn't tolerate dangling symlinks in a directory
    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(ctx, root, rpms = ctx.files.rpms)

    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))
    release = ctx.actions.declare_file("{name}_os-release".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(root)
    args.add("--out", out)
    args.add("--release", release)
    args.add_all("--extra", ctx.files.extra)

    ctx.actions.run(
        mnemonic = "MkosiFinishRoot",
        executable = tc.sandbox,
        arguments = [ctx.file._finish_script.path, args],
        outputs = [out, release],
        inputs = [root, ctx.file._finish_script] + ctx.files.extra,
        tools = tc.files,
    )

    return [
        DefaultInfo(files = depset([out])),
        RootInfo(os_release = release),
    ]

dnf_root = rule(
    implementation = _dnf_root_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
        "extra": attr.label_list(allow_files = [".tar"]),
        "_finish_script": attr.label(
            default = ":finish_root.sh",
            allow_single_file = True,
        ),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _root_impl(name, visibility, **kwargs):
    extra = kwargs.pop("extra")
    locked_rpms(name = name + ".lock", **kwargs)
    dnf_root(
        name = name,
        visibility = visibility,
        extra = extra,
        **kwargs
    )

root = macro(
    implementation = _root_impl,
    inherit_attrs = dnf_root,
)
