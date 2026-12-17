"""Analysis tests for the image macro."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("//:providers.bzl", "RootInfo")

def _sysupdate_bundle_test_impl(ctx):
    env = analysistest.begin(ctx)
    target = analysistest.target_under_test(env)

    prefix = target.label.package

    actual = {}
    for action in analysistest.target_actions(env):
        if action.mnemonic != "Symlink":
            continue
        [link] = action.outputs.to_list()
        [target] = action.inputs.to_list()
        actual[paths.relativize(link.short_path, prefix)] = paths.relativize(target.short_path, prefix)
    asserts.equals(env, ctx.attr.expected_names, actual)

    return analysistest.end(env)

sysupdate_bundle_test = analysistest.make(
    _sysupdate_bundle_test_impl,
    attrs = {"expected_names": attr.string_dict(mandatory = True)},
)

def _sysupdate_partitions_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, "has no partitions to serve")
    return analysistest.end(env)

sysupdate_partitions_test = analysistest.make(
    _sysupdate_partitions_test_impl,
    expect_failure = True,
)

def _fake_root_impl(ctx):
    root = ctx.actions.declare_file(ctx.label.name + ".tar")
    ctx.actions.write(root, "")
    modules = ctx.actions.declare_file(ctx.label.name + "_modules.tar")
    ctx.actions.write(modules, "")
    efi = ctx.actions.declare_file(ctx.label.name + ".efi.stub")
    ctx.actions.write(efi, "")
    release = ctx.actions.declare_file(ctx.label.name + "_os-release")
    ctx.actions.write(release, "")
    os_release_flags = ctx.attr.os_release | {
        k: v[BuildSettingInfo].value
        for k, v in ctx.attr.os_release_flags.items()
    }

    return [
        DefaultInfo(files = depset([root])),
        RootInfo(
            os_release = release,
            os_release_flags = os_release_flags,
            modules = modules,
            efi = efi,
            arch = "x86_64",
        ),
    ]

fake_root = rule(
    implementation = _fake_root_impl,
    attrs = {
        "os_release": attr.string_dict(),
        "os_release_flags": attr.string_keyed_label_dict(providers = [BuildSettingInfo]),
    },
)
