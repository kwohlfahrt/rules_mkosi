"""Rules for booting images in a VM"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "ImageInfo")

def _single_file(target):
    [file] = target[DefaultInfo].files.to_list()
    return file

def _vm_args(ctx):
    runfiles = [ctx.file._vm_sh, ctx.file.image]
    args = [
        ctx.file.image.short_path,
        "--disk-size",
        ctx.attr.disk_size,
        "--disk-bus",
        ctx.attr.disk_bus,
    ]
    if ctx.attr.root_password:
        args += ["--root-password", ctx.attr.root_password]
    for extra in ctx.attr.cmdline_extra:
        args += ["--cmdline-extra", extra]
    if ctx.attr.tpm:
        args.append("--tpm")

    credentials = {name: _single_file(target) for name, target in ctx.attr.credentials.items()}
    for unit in ctx.files.units:
        credentials["systemd.extra-unit." + unit.basename] = unit
    for name, file in credentials.items():
        runfiles.append(file)
        args += ["--credential", name, file.short_path]

    args += ["--", "-m", ctx.attr.memory, "-smp", str(ctx.attr.cpus)]
    return args, runfiles

def _write_wrapper(ctx, command):
    out = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.write(
        out,
        "".join([
            "#!/usr/bin/env bash\n",
            "exec {} \"$@\"\n".format(" ".join([shell.quote(a) for a in command])),
        ]),
        is_executable = True,
    )
    return out

def _vm_impl(ctx):
    args, runfiles = _vm_args(ctx)
    out = _write_wrapper(ctx, [ctx.file._vm_sh.short_path] + args)
    return [DefaultInfo(
        executable = out,
        runfiles = ctx.runfiles(files = runfiles),
    )]

_SYSTEMD_UNIT_TYPES = [".service", ".timer", ".path", ".socket", ".target", ".mount"]

_VM_ATTRS = {
    "image": attr.label(allow_single_file = [".raw"], providers = [ImageInfo], mandatory = True),
    "disk_size": attr.string(default = "4G"),
    "disk_bus": attr.string(default = "virtio-blk", values = ["virtio-blk", "virtio-scsi"]),
    "memory": attr.string(default = "2G"),
    "cpus": attr.int(default = 2),
    "credentials": attr.string_keyed_label_dict(allow_files = True),
    "units": attr.label_list(allow_files = _SYSTEMD_UNIT_TYPES),
    "cmdline_extra": attr.string_list(),
    "root_password": attr.string(),
    "tpm": attr.bool(default = False),
    "_vm_sh": attr.label(default = ":vm.sh", allow_single_file = [".sh"]),
}

vm = rule(
    implementation = _vm_impl,
    doc = "Boot an image under qemu, with the serial console on the terminal",
    executable = True,
    attrs = _VM_ATTRS,
)

def _vm_test_impl(ctx):
    args, runfiles = _vm_args(ctx)

    expected = ctx.actions.declare_file(ctx.label.name + ".expected")
    ctx.actions.write(expected, ctx.attr.expect + "\n")
    runfiles += [ctx.file._vm_test_sh, expected]

    out = _write_wrapper(ctx, [
        ctx.file._vm_test_sh.short_path,
        ctx.file._vm_sh.short_path,
        expected.short_path,
    ] + args)
    return [
        DefaultInfo(executable = out, runfiles = ctx.runfiles(files = runfiles)),
        # qemu needs the host's accelerator, firmware and tools.
        testing.ExecutionInfo({"local": "", "no-sandbox": ""}),
    ]

vm_test = rule(
    implementation = _vm_test_impl,
    doc = """Boot an image under qemu and check the result.""",
    test = True,
    attrs = _VM_ATTRS | {
        "expect": attr.string(default = "running"),
        "_vm_test_sh": attr.label(default = ":vm_test.sh", allow_single_file = [".sh"]),
    },
)
