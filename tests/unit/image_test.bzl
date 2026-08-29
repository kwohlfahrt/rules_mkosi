"""Analysis tests for the image macro."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("//:providers.bzl", "ImageInfo")

def _image_names_test_impl(ctx):
    env = analysistest.begin(ctx)
    target = analysistest.target_under_test(env)
    expected = ctx.attr.expected_name

    asserts.equals(
        env,
        ["{name}.raw".format(name = expected)],
        sorted([f.basename for f in target[DefaultInfo].files.to_list()]),
    )
    asserts.equals(
        env,
        "{name}_hashes.json".format(name = expected),
        target[ImageInfo].hashes.basename,
    )
    asserts.equals(env, expected, target[ImageInfo].partitions.basename)

    return analysistest.end(env)

image_names_test = analysistest.make(
    _image_names_test_impl,
    attrs = {"expected_name": attr.string(mandatory = True)},
)
