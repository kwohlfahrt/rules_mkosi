"""Analysis tests for the image macro."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

def _image_names_test_impl(ctx):
    env = analysistest.begin(ctx)

    [action] = [a for a in analysistest.target_actions(env) if a.mnemonic == "MkosiRepart"]
    idx = action.argv.index("--name")
    asserts.equals(env, ctx.attr.expected_name, action.argv[idx + 1])

    return analysistest.end(env)

image_names_test = analysistest.make(
    _image_names_test_impl,
    attrs = {"expected_name": attr.string(mandatory = True)},
)
