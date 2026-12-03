"""Analysis tests for the image macro."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("//:providers.bzl", "RpmsInfo")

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

def _fake_rpms_impl(ctx):
    rpm = ctx.actions.declare_file(ctx.label.name + ".rpm")
    ctx.actions.write(rpm, "")
    return [
        DefaultInfo(files = depset([rpm])),
        RpmsInfo(lock = None, keys = depset()),
    ]

fake_rpms = rule(implementation = _fake_rpms_impl)
