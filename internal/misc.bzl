"""Miscellaneous helper utilities"""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")

ARCHITECTURES = {
    "@platforms//cpu:x86_64": "x86_64",
    "@platforms//cpu:aarch64": "aarch64",
}

SUPPORTED_ARCHITECTURES = set(ARCHITECTURES.values())

ArchInfo = provider(
    doc = "System architecture info",
    fields = {"name": "The Bazel architecture name"},
)

def _arch_impl(ctx):
    return [ArchInfo(name = ctx.attr.arch)]

arch = rule(
    implementation = _arch_impl,
    attrs = {"arch": attr.string(values = ARCHITECTURES.values(), mandatory = True)},
)

def qemu_arch(arch):
    if arch not in SUPPORTED_ARCHITECTURES:
        fail("Unknown architecture: {}".format(arch))
    return arch

def rpm_arch(arch):
    if arch not in SUPPORTED_ARCHITECTURES:
        fail("Unknown architecture: {}".format(arch))
    return arch

_systemd_architectures = {
    "x86_64": "x86-64",
    "aarch64": "arm64",
}

def systemd_arch(arch):
    return _systemd_architectures[arch]

def write_wrapper(ctx, executable, args):
    out = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.write(
        out,
        "".join([
            "#!/usr/bin/env bash\n",
            "exec {exe} {args} \"$@\"\n".format(
                exe = shell.quote(paths.join(".", executable.short_path)),
                args = " ".join([shell.quote(a) for a in args]),
            ),
        ]),
        is_executable = True,
    )
    return out

def _wrapper_impl(ctx):
    runfiles = ctx.attr.binary[DefaultInfo].default_runfiles
    runfiles = runfiles.merge_all([d[DefaultInfo].default_runfiles for d in ctx.attr.data])

    args = [ctx.expand_location(arg, targets = ctx.attr.data) for arg in ctx.attr.arguments]
    out = write_wrapper(ctx, ctx.executable.binary, args)
    return [DefaultInfo(executable = out, runfiles = runfiles)]

wrapper = rule(
    implementation = _wrapper_impl,
    executable = True,
    attrs = {
        "binary": attr.label(executable = True, cfg = "target", mandatory = True),
        "arguments": attr.string_list(),
        "data": attr.label_list(),
    },
)
