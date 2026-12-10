"""Miscellaneous helper utilities"""

load("@bazel_skylib//lib:shell.bzl", "shell")

SYSTEMD_ARCHITECTURES = {
    "@platforms//cpu:x86_64": "x86-64",
    "@platforms//cpu:aarch64": "arm64",
}

RPM_ARCHITECTURES = {
    "@platforms//cpu:x86_64": "x86_64",
    "@platforms//cpu:aarch64": "aarch64",
}

ArchInfo = provider(
    doc = "System architecture info",
    fields = {
        "systemd": "The systemd architecture name",
        "rpm": "The RPM architecture name",
    },
)

def _arch_impl(ctx):
    return [ArchInfo(systemd = ctx.attr.systemd, rpm = ctx.attr.rpm)]

arch = rule(
    implementation = _arch_impl,
    attrs = {
        "systemd": attr.string(values = SYSTEMD_ARCHITECTURES.values(), mandatory = True),
        "rpm": attr.string(values = RPM_ARCHITECTURES.values(), mandatory = True),
    },
)

def write_wrapper(ctx, command):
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

def _wrapper_impl(ctx):
    exe = ctx.executable.binary
    runfiles = ctx.attr.binary[DefaultInfo].default_runfiles
    runfiles = runfiles.merge(ctx.runfiles(files = [exe] + ctx.files.data))

    args = [ctx.expand_location(arg, targets = ctx.attr.data) for arg in ctx.attr.arguments]
    out = write_wrapper(ctx, [exe.short_path] + args)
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
