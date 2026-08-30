"""Analysis tests for the image macro."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("//:providers.bzl", "ImageInfo")

def _image_names_test_impl(ctx):
    env = analysistest.begin(ctx)
    target = analysistest.target_under_test(env)

    asserts.equals(env, ctx.attr.expected_name, target[ImageInfo].name)

    return analysistest.end(env)

image_names_test = analysistest.make(
    _image_names_test_impl,
    attrs = {"expected_name": attr.string(mandatory = True)},
)
