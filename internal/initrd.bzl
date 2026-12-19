"""Rules for building initrds"""

load(":dnf.bzl", "dnf_install", "locked_rpms")

def _cpio_archive_impl(ctx):
    tc = ctx.toolchains["//toolchain:mkosi"]
    out = ctx.actions.declare_file("{name}.img".format(name = ctx.label.name))

    args = ctx.actions.args()
    args.add(ctx.file.root)
    args.add_all(ctx.files.extras, before_each = "--extra")
    args.add("--out", out)
    if ctx.attr.init:
        args.add("--init")
    ctx.actions.run(
        mnemonic = "MkosiFinishInitrd",
        executable = tc.sandbox,
        arguments = [ctx.file._finish_script.path, args],
        outputs = [out],
        inputs = [ctx.file.root, ctx.file._finish_script] + ctx.files.extras,
        tools = tc.files,
        execution_requirements = tc.execution_requirements,
    )
    return [DefaultInfo(files = depset([out]))]

_cpio_archive_attrs = {
    "init": attr.bool(default = True, doc = "Populate `/init` and `/etc/initrd-release`"),
    "extras": attr.label_list(
        allow_files = [".tar"],
        doc = "Extra archives to unpack on top of the installed packages. All files will be owned by `root:root`.",
    ),
}

cpio_archive = rule(
    implementation = _cpio_archive_impl,
    attrs = _cpio_archive_attrs | {
        "root": attr.label(allow_single_file = [".tar"], mandatory = True),
        "_finish_script": attr.label(default = ":finish_initrd.sh", allow_single_file = [".sh"]),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _initrd_impl(name, visibility, init, extras, **kwargs):
    locked_rpms(name = name + ".lock", **kwargs)
    dnf_install(name = name + "_root", rpms = kwargs["rpms"])
    cpio_archive(
        name = name,
        root = ":" + name + "_root",
        init = init,
        extras = extras,
        visibility = visibility,
    )

initrd = macro(
    implementation = _initrd_impl,
    doc = "Build an initrd.",
    inherit_attrs = locked_rpms,
    attrs = {"baseroot": None} | _cpio_archive_attrs,
)
