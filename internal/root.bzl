"""Rules for finalizing and building an image."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "locked_rpms")

def finish_root(ctx, out, *, release, extras, root):
    tc = ctx.toolchains["//toolchain:mkosi"]
    cmd = """
        set -eu

        root=$(mktemp -d)
        tar -xf {root} -C "$root"

        mkdir -p "$root"/usr/local/lib/tmpfiles.d
        echo "f /etc/security/namespace.conf - - - -" > "$root"/usr/local/lib/tmpfiles.d/user.conf
        echo "f /etc/authselect/authselect.conf - - - - local" >> "$root"/usr/local/lib/tmpfiles.d/user.conf

        mkdir -p "$root"/usr/lib/credstore/
        echo "us" > "$root"/usr/lib/credstore/firstboot.keymap
        echo "UTC" > "$root"/usr/lib/credstore/firstboot.timezone

        systemd-firstboot --root="$root" --force --timezone=UTC --keymap=us

        for extra in {extras}; do
            cp -a --update=none-fail "$extra"/. "$root"
        done

        tar -cf {out} -C "$root" .
        cp "$root"/usr/lib/os-release {release}
    """.format(
        root = shell.quote(root.path),
        out = shell.quote(out.path),
        release = shell.quote(release.path),
        extras = " ".join([shell.quote(extra.path) for extra in extras]),
    )
    ctx.actions.run(
        mnemonic = "FinishRoot",
        executable = tc.sandbox,
        arguments = ["bash", "-c", cmd],
        outputs = [out, release],
        inputs = [root] + extras,
        tools = tc.files,
    )

def _dnf_root_impl(ctx):
    # Produce a tar file, because Bazel doesn't tolerate dangling symlinks in a directory
    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(ctx, root, rpms = ctx.files.rpms)
    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))
    release = ctx.actions.declare_file("{name}_os-release".format(name = ctx.label.name))
    finish_root(
        ctx,
        out,
        root = root,
        extras = ctx.files.extra + ctx.files._extra,
        release = release,
    )
    return [
        DefaultInfo(files = depset([out])),
        RootInfo(os_release = release),
    ]

dnf_root = rule(
    implementation = _dnf_root_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo]),
        "extra": attr.label_list(allow_files = True),
        "_extra": attr.label(default = "extra", allow_single_file = True),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _root_impl(name, visibility, **kwargs):
    extra = kwargs.pop("extra")
    locked_rpms(name = name + ".lock", **kwargs)
    dnf_root(
        name = name,
        visibility = visibility,
        extra = extra,
        **kwargs
    )

root = macro(
    implementation = _root_impl,
    inherit_attrs = dnf_root,
)
