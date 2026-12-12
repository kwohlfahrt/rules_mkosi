"""Configuration transitions for the VM test build"""

load("//:providers.bzl", "ExtensionBundleInfo", "ExtensionInfo", "ExtensionRootInfo", "ImageInfo", "RootInfo")

_SETTINGS = {
    "image_version": "//tests/vm:image_version",
    "sysext_version": "//tests/vm:sysext_version",
}

def _versions_impl(settings, attr):
    return {
        label: getattr(attr, name) or settings[label]
        for name, label in _SETTINGS.items()
    }

_versions = transition(
    implementation = _versions_impl,
    inputs = _SETTINGS.values(),
    outputs = _SETTINGS.values(),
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

def _at_version_impl(ctx):
    [target] = ctx.attr.target
    return [target[p] for p in _PROVIDERS if p in target]

at_version = rule(
    implementation = _at_version_impl,
    attrs = {
        "target": attr.label(cfg = _versions, mandatory = True),
        "image_version": attr.string(),
        "sysext_version": attr.string(),
    },
)
