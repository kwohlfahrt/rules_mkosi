"""Rules for finalizing and building an image."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("@bazel_skylib//rules:diff_test.bzl", "diff_test")
load("//:providers.bzl", "RootInfo", "RpmsInfo")
load(":dnf.bzl", "dnf_install", "dnf_lockfile", "dnf_lockfile_update", "rpms_lockfile")

def finish_root(ctx, out, *, release, extras, root):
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
    ctx.actions.run_shell(
        mnemonic = "FinishRoot",
        outputs = [out, release],
        inputs = [root] + extras,
        command = cmd,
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
    exec_compatible_with = ["//:dnf"],
)

def _root_impl(name, visibility, **kwargs):
    tags = kwargs.pop("tags", None) or []
    rpms = kwargs.pop("rpms")
    extra = kwargs.pop("extra")
    dnf_lockfile(
        name = name + ".lock",
        tags = tags + ["manual"],
        **kwargs
    )
    dnf_lockfile_update(
        name = name + ".lock.update",
        visibility = visibility,
        lock = ":" + name + ".lock",
        dst = name + ".lock.json",
        tags = tags + ["manual"],
    )
    rpms_lockfile(
        name = name + "-rpms.lock",
        visibility = visibility,
        rpms = rpms,
        tags = tags,
    )
    diff_test(
        name = name + ".lock.test",
        file1 = ":" + name + "-rpms.lock",
        file2 = ":" + name + ".lock",
        failure_message = "Lockfile content has drifted!",
        tags = tags + ["local"],
    )
    dnf_root(
        name = name,
        visibility = visibility,
        tags = tags,
        rpms = rpms,
        extra = extra,
        **kwargs
    )

root = macro(
    implementation = _root_impl,
    inherit_attrs = dnf_root,
)
