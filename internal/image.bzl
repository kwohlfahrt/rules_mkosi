"""Rules for finalizing and building an image."""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "DnfRootInfo", "DnfLockInfo")
load(":dnf.bzl", "dnf_install", "dnf_lockfile", "dnf_lockfile_update")

def finish_root(ctx, out, *, root):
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

        systemd-firstboot --root="$root" --force \
            --timezone=UTC --keymap=us

        tar -cf {out} -C "$root" .
    """.format(
        root = shell.quote(root.path),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "FinishRoot",
        outputs = [out],
        inputs = [root],
        command = cmd,
        use_default_shell_env = False,
    )

def _dnf_root_impl(ctx):
    # Produce a tar file, because Bazel doesn't tolerate dangling symlinks in a directory
    root = ctx.actions.declare_file("{name}_root.tar".format(name = ctx.label.name))
    dnf_install(
        ctx,
        root,
        pkgs = ctx.attr.pkgs,
        rpms = ctx.files.rpms,
        lock = ctx.attr.rpms[DnfLockInfo],
        release = ctx.attr.release,
        config = ctx.file._dnf_conf,
    )
    out = ctx.actions.declare_file("{name}.tar".format(name = ctx.label.name))
    finish_root(
        ctx,
        out,
        root = root,
    )
    return [
        DefaultInfo(files = depset([out])),
        DnfRootInfo(root = out, release = ctx.attr.release),
    ]

dnf_root = rule(
    implementation = _dnf_root_impl,
    attrs = {
        "pkgs": attr.string_list(),
        "release": attr.string(default = "44"),
        "rpms": attr.label(allow_files = [".rpm"], providers = [DnfLockInfo]),
        "_dnf_conf": attr.label(
            default = "dnf/dnf.conf",
            allow_single_file = True,
        ),
    },
    exec_compatible_with = ["//:dnf"],
)

def _root_impl(name, visibility, **kwargs):
    tags = kwargs.pop("tags", None) or []
    rpms = kwargs.pop("rpms")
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
    dnf_root(
        name = name,
        visibility = visibility,
        tags = tags,
        rpms = rpms,
        **kwargs
    )

root = macro(
    implementation = _root_impl,
    inherit_attrs = dnf_root,
)

def repart(ctx, out, *, uki, root, repart_d):
    cmd = """
        set -eu

        root=$(mktemp -d)
        tar -C "$root" -xf {root}

        efi="$root"/efi/EFI/Linux/boot.efi
        mkdir -p $(dirname "$efi")
        cp {uki} "$efi"

        # $SYSTEMD_ESP_PATH skips the FAT/GPT validation that --esp-path performs;
        SYSTEMD_ESP_PATH=/efi bootctl install --root="$root" \
            --install-source=image --variables=no --random-seed=no

        systemd-repart --empty=create --size=auto --dry-run=no \
            --offline=yes --discard=yes --no-pager \
            --definitions={repart_d} --copy-source="$root" {out}
    """.format(
        root = shell.quote(root.path),
        uki = shell.quote(uki.path),
        repart_d = shell.quote(repart_d.path),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "Repart",
        outputs = [out],
        inputs = [root, uki, repart_d],
        command = cmd,
        use_default_shell_env = False,
    )

def _image_impl(ctx):
    out = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    repart(
        ctx,
        out,
        uki = ctx.file.uki,
        root = ctx.file.root,
        repart_d = ctx.file._repart_d,
    )
    return [DefaultInfo(files = depset([out]))]

image = rule(
    implementation = _image_impl,
    attrs = {
        "root": attr.label(allow_single_file = [".tar"]),
        "uki": attr.label(allow_single_file = [".efi"]),
        "_repart_d": attr.label(
            default = "repart.d",
            allow_single_file = [".d"],
        ),
    },
    exec_compatible_with = ["@platforms//os:linux"],
)
