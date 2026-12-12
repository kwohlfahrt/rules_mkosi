"""Configuration transitions for the cross test build"""

load("//:providers.bzl", "ExtensionInfo", "ExtensionRootInfo", "ImageInfo", "RootInfo", "ExtensionBundleInfo")

def _platforms_impl(settings, attr):
    return {
        "//command_line_option:platforms": attr.platforms or settings["//command_line_option:platforms"],
    }

_platforms = transition(
    implementation = _platforms_impl,
    inputs = ["//command_line_option:platforms"],
    outputs = ["//command_line_option:platforms"],
)

_PROVIDERS = [
    DefaultInfo,
    OutputGroupInfo,
    ImageInfo,
    ExtensionInfo,
    RootInfo,
    ExtensionRootInfo,
    ExtensionBundleInfo,
]

def _for_platforms_impl(ctx):
    [target] = ctx.attr.target
    return [target[p] for p in _PROVIDERS if p in target]

for_platforms = rule(
    implementation = _for_platforms_impl,
    attrs = {
        "target": attr.label(cfg = _platforms, mandatory = True),
        "platforms": attr.string_list(),
    },
)
