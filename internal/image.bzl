"""Rules for assembling image files"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "ImageInfo")
load(":uki.bzl", "uki")

def repart(ctx, out, hashes, *, root, repart_d, sysexts = [], uki = None, base = None):
    """Assemble a root filesystem into a disk image"""

    inputs = [root]
    cmds = ["""
        set -eu
        shopt -s nullglob

        root=$(mktemp -d)
        tar -C "$root" -xf {root}
    """.format(root = shell.quote(root.path))]

    if uki != None:
        inputs.append(uki)
        cmds.append("""
            efi="$root"/efi/EFI/Linux/boot.efi
            mkdir -p $(dirname "$efi")
            cp {uki} "$efi"

            # $SYSTEMD_ESP_PATH skips the FAT/GPT validation that --esp-path performs;
            SYSTEMD_ESP_PATH=/efi bootctl install --root="$root" \\
                --install-source=image --variables=no --random-seed=no
        """.format(uki = shell.quote(uki.path)))
        defer = ""
    else:
        defer = "--defer-partitions=esp"

    if base != None:
        inputs.append(base)
        cmds.append("install {base} {out}".format(
            base = shell.quote(base.path),
            out = shell.quote(out.path),
        ))
        empty = "refuse"
    else:
        empty = "create"

    if sysexts:
        inputs.extend(sysexts)
        cmds.append("""
            mkdir -p "$root"/usr/share/extensions
            cp -t "$root"/usr/share/extensions {sysexts}

            sysext_wants="$root"/usr/lib/systemd/system/systemd-sysext.service.wants/
            mkdir -p "$sysext_wants"
            for sysext in "$root"/usr/share/extensions/*; do
                ln -s ../link-sysext@.service "$sysext_wants"/link-sysext@$(basename "$sysext" .raw).service
            done
        """.format(
            sysexts = " ".join([shell.quote(s.path) for s in sysexts]),
        ))

    inputs.append(repart_d)

    tc = ctx.toolchains["//toolchain:mkosi"]
    cmds.append("""
        PATH="$(realpath $(dirname {mkfs_erofs})):$PATH" \\
            systemd-repart --empty={empty} --size=auto --dry-run=no \\
            --offline=yes --discard=yes --no-pager --json=pretty \\
            --definitions={repart_d} --copy-source="$root" \\
            {defer} {out} > {hashes}
    """.format(
        repart_d = shell.quote(repart_d.path),
        out = shell.quote(out.path),
        empty = empty,
        hashes = shell.quote(hashes.path),
        defer = defer,
        mkfs_erofs = shell.quote(tc.mkfs_erofs.path),
    ))
    ctx.actions.run_shell(
        mnemonic = "Repart",
        outputs = [out, hashes],
        inputs = inputs,
        tools = tc.files,
        command = "\n".join(cmds),
    )

def _partitions_impl(ctx):
    img = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    hashes = ctx.actions.declare_file("{name}_hashes.json".format(name = ctx.label.name))
    repart(
        ctx,
        img,
        hashes,
        uki = ctx.file.uki,
        root = ctx.file.root,
        repart_d = ctx.file._repart_d,
        sysexts = ctx.files.sysexts,
        base = ctx.file.base,
    )
    return [
        DefaultInfo(files = depset([img])),
        ImageInfo(hashes = hashes, bootable = ctx.file.uki != None),
    ]

partitions = rule(
    implementation = _partitions_impl,
    attrs = {
        "root": attr.label(
            allow_single_file = [".tar"],
            mandatory = True,
        ),
        "uki": attr.label(allow_single_file = [".efi"]),
        "base": attr.label(allow_single_file = [".raw"]),
        "sysexts": attr.label_list(allow_files = True),
        "_repart_d": attr.label(
            default = "repart.d",
            allow_single_file = [".d"],
        ),
    },
    toolchains = ["//toolchain:mkosi"],
    exec_compatible_with = ["//:dnf"],
)

def _image_impl(name, visibility, initrds, cmdline, **kwargs):
    partitions(name = name + "_base", **kwargs)
    uki(
        name = name + "_uki",
        visibility = visibility,
        root = kwargs["root"],
        initrds = initrds,
        image = name + "_base",
        cmdline = cmdline,
    )
    partitions(
        name = name,
        visibility = visibility,
        uki = name + "_uki",
        base = name + "_base",
        **kwargs
    )

image = macro(
    implementation = _image_impl,
    inherit_attrs = partitions,
    attrs = {
        "uki": None,
        "base": None,
        "initrds": attr.label_list(allow_files = [".img"]),
        "cmdline": attr.string_list(default = ["root=tmpfs"]),
    },
)
