"""Configuration transitions for the VM test build"""

load("//:providers.bzl", "ImageInfo", "SysextInfo")

def _next_version_impl(_settings, attr):
    return {"//tests/vm:image_version": attr.version}

_next_version = transition(
    implementation = _next_version_impl,
    inputs = [],
    outputs = ["//tests/vm:image_version"],
)

_PROVIDERS = [DefaultInfo, OutputGroupInfo, ImageInfo, SysextInfo]

def _at_version_impl(ctx):
    [target] = ctx.attr.target
    return [target[p] for p in _PROVIDERS if p in target]

at_version = rule(
    implementation = _at_version_impl,
    attrs = {
        "target": attr.label(cfg = _next_version, mandatory = True),
        "version": attr.string(mandatory = True),
    },
)
