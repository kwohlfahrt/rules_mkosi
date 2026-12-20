"""Rules for booting images in a VM, for testing"""

load("//:providers.bzl", "ImageInfo")
load(":misc.bzl", "ARCHITECTURES", "qemu_arch", "write_wrapper")

def _single_file(target):
    [file] = target[DefaultInfo].files.to_list()
    return file

def _vm_args(ctx):
    runfiles = ctx.runfiles(files = [ctx.file._vm_sh, ctx.file.image])
    if ctx.attr.arch:
        arch = ctx.attr.arch
    elif len(ctx.attr.image[ImageInfo].architectures) == 1:
        [arch] = ctx.attr.image[ImageInfo].architectures
    else:
        fail("Multi-platform images are not yet supported.")

    args = [
        ctx.file.image.short_path,
        "--disk-size",
        ctx.attr.disk_size,
        "--disk-bus",
        ctx.attr.disk_bus,
        "--arch",
        qemu_arch(arch),
    ]
    if ctx.attr.root_password:
        args += ["--root-password", ctx.attr.root_password]
    for extra in ctx.attr.cmdline_extra:
        args += ["--cmdline-extra", extra]
    for address, server in ctx.attr.sysupdates.items():
        args += ["--sysupdate", address, server[DefaultInfo].files_to_run.executable.short_path]
        runfiles = runfiles.merge(server[DefaultInfo].default_runfiles)
    if ctx.attr.tpm:
        args.append("--tpm")

    credentials = {name: _single_file(target) for name, target in ctx.attr.credentials.items()}
    for unit in ctx.files.units:
        credentials["systemd.extra-unit." + unit.basename] = unit
    for name, file in credentials.items():
        args += ["--credential", name, file.short_path]
    runfiles = runfiles.merge(ctx.runfiles(files = credentials.values()))

    args += ["--", "-m", ctx.attr.memory, "-smp", str(ctx.attr.cpus)]
    return args, runfiles

def _vm_impl(ctx):
    args, runfiles = _vm_args(ctx)
    out = write_wrapper(ctx, ctx.file._vm_sh, args)
    return [DefaultInfo(executable = out, runfiles = runfiles)]

_SYSTEMD_UNIT_TYPES = [".service", ".timer", ".path", ".socket", ".target", ".mount"]

_VM_ATTRS = {
    "image": attr.label(allow_single_file = [".raw"], providers = [ImageInfo], mandatory = True),
    "disk_size": attr.string(default = "4G"),
    "disk_bus": attr.string(default = "virtio-blk", values = ["virtio-blk", "virtio-scsi"]),
    "memory": attr.string(default = "1G"),
    "cpus": attr.int(default = 1),
    "credentials": attr.string_keyed_label_dict(allow_files = True, doc = "Credentials to inject via SMBIOS."),
    "units": attr.label_list(allow_files = _SYSTEMD_UNIT_TYPES, doc = "Systemd units to inject via SMBIOS."),
    "cmdline_extra": attr.string_list(doc = "Extra kernel command-line."),
    "root_password": attr.string(),
    "tpm": attr.bool(default = False, doc = "Whether to expose a TPM device."),
    "sysupdates": attr.string_keyed_label_dict(
        doc = "`sysupdate_server` targets to run, keyed by the `address:port` in QEMU's user network.",
    ),
    "arch": attr.string(values = ARCHITECTURES.values()),
    "_vm_sh": attr.label(default = ":vm.sh", allow_single_file = [".sh"]),
}

vm = rule(
    implementation = _vm_impl,
    doc = "Boot an image under qemu, with the serial console on the terminal",
    executable = True,
    attrs = _VM_ATTRS,
)

_units = ["B", "K", "M", "G", "T", "P", "E"]

def _parse_memory_mb(memory):
    if memory[-1] in _units:
        qty, unit = memory[:-1], memory[-1]
    else:
        qty, unit = memory, "M"
    qty = int(qty)
    exp = _units.index(unit)
    bytes = qty << (10 * exp)

    # Bazel docs say MB, but they calculate MiB
    return bytes // (1 << 20)

def _vm_test_impl(ctx):
    args, runfiles = _vm_args(ctx)

    expected = ctx.actions.declare_file(ctx.label.name + ".expected")
    ctx.actions.write(expected, ctx.attr.expect)
    runfiles = runfiles.merge(ctx.runfiles(files = [ctx.file._vm_test_sh, expected]))

    out = write_wrapper(
        ctx,
        ctx.file._vm_test_sh,
        [
            ctx.file._vm_sh.short_path,
            expected.short_path,
        ] + args,
    )

    memory_mb = _parse_memory_mb(ctx.attr.memory)
    return [
        DefaultInfo(executable = out, runfiles = runfiles),
        # qemu needs the host's accelerator, firmware and tools.
        testing.ExecutionInfo({
            "local": "",
            "no-sandbox": "",
            "cpu:%d" % ctx.attr.cpus: "",
            "resources:memory:%d" % memory_mb: "",
        }),
    ]

vm_test = rule(
    implementation = _vm_test_impl,
    doc = """Boot an image under qemu and check the result.""",
    test = True,
    attrs = _VM_ATTRS | {
        "expect": attr.string(
            default = "running\n",
            doc = "Output to expect on the VM's `test.result` virtio port",
        ),
        "_vm_test_sh": attr.label(default = ":vm_test.sh", allow_single_file = [".sh"]),
    },
    # Don't use the default exec group, we run foreign targets via QEMU TCG
    exec_groups = {"test": exec_group()},
)
