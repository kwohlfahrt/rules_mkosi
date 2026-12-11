"""Analysis tests for the image macro."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("@bazel_skylib//rules:common_settings.bzl", "BuildSettingInfo")
load("//:providers.bzl", "RootInfo")

def _image_names_test_impl(ctx):
    env = analysistest.begin(ctx)
    target = analysistest.target_under_test(env)

    ukis = target[OutputGroupInfo].ukis.to_list()
    asserts.equals(env, ctx.attr.expected_name, ukis[0].basename)

    return analysistest.end(env)

image_names_test = analysistest.make(
    _image_names_test_impl,
    attrs = {"expected_name": attr.string(mandatory = True)},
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
