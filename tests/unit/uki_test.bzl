"""Unit tests for uki.bzl"""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//internal:uki.bzl", "expand")

_ATTRS = {"IMAGE_ID": "mkosi", "IMAGE_VERSION": "0.1.0"}

def _expand_test_impl(ctx):
    env = unittest.begin(ctx)

    asserts.equals(env, "mkosi", expand("%M", _ATTRS))
    asserts.equals(env, "mkosi_0.1.0", expand("%M_%A", _ATTRS))
    asserts.equals(env, "plain", expand("plain", _ATTRS))
    asserts.equals(env, "100%", expand("100%%", _ATTRS))
    asserts.equals(env, "100%", expand("100%", _ATTRS))
    asserts.equals(env, "%M", expand("%%M", _ATTRS))
    asserts.equals(env, "%mkosi", expand("%%%M", _ATTRS))
    asserts.equals(env, "pre-mkosi-post", expand("pre-%M-post", _ATTRS))

    return unittest.end(env)

expand_test = unittest.make(_expand_test_impl)

def uki_test_suite(name):
    unittest.suite(name, expand_test)
