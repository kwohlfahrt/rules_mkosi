"""Rules for assembling image files"""

load("@bazel_skylib//lib:shell.bzl", "shell")
load("//:providers.bzl", "ImageInfo")
load(":sysext.bzl", "bundle_sysexts")
load(":uki.bzl", "uki")

def repart(ctx, out, partitions, hashes, *, root, repart_d, extras, uki = None, base = None, sector_size = None):
    """Assemble a root filesystem into a disk image"""

    inputs = [root] + repart_d
    cmds = ["""
        set -eu
        shopt -s nullglob

        root=$(mktemp -d)
        tar -C "$root" -xf {root}
    """.format(root = shell.quote(root.path))]

    repart_args = ["--definitions=" + shell.quote(r.path) for r in repart_d]
    if sector_size != 0:
        repart_args.append("--sector-size={sector_size}".format(sector_size = sector_size))

    inputs.extend(extras)
    for extra in extras:
        cmds.append('tar -xf {extra} -C "$root"'.format(
            extra = shell.quote(extra.path),
        ))

    if uki != None:
        inputs.append(uki)
        cmds.append("""
            efi="$root"/efi/EFI/Linux/boot.efi
            mkdir -p $(dirname "$efi")
            cp {uki} "$efi"

            # $SYSTEMD_ESP_PATH skips the FAT/GPT validation that --esp-path performs;
            SYSTEMD_ESP_PATH=/efi bootctl install --root="$root" \\
                --install-source=image --variables=no --random-seed=no

            cp -t {partitions} "$efi"
        """.format(
            uki = shell.quote(uki.path),
            partitions = shell.quote(partitions.path),
        ))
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

    tc = ctx.toolchains["//toolchain:mkosi"]
    cmds.append("""
        systemd-repart --empty={empty} --size=auto --dry-run=no \\
            --offline=yes --discard=yes --no-pager --json=pretty \\
            {args} --copy-source="$root" \\
            {defer} --split=yes {out} > {hashes}

        mv -t {partitions} "$(dirname {out})/$(basename {out} .raw)".*.raw
    """.format(
        out = shell.quote(out.path),
        partitions = shell.quote(partitions.path),
        empty = empty,
        hashes = shell.quote(hashes.path),
        defer = defer,
        args = " ".join(repart_args),
    ))
    ctx.actions.run(
        mnemonic = "MkosiRepart",
        executable = tc.sandbox,
        arguments = ["bash", "-c", "\n".join(cmds)],
        outputs = [out, hashes, partitions],
        inputs = inputs,
        tools = tc.files,
    )

def _partitions_impl(ctx):
    img = ctx.actions.declare_file("{name}.raw".format(name = ctx.label.name))
    hashes = ctx.actions.declare_file("{name}_hashes.json".format(name = ctx.label.name))
    partitions = ctx.actions.declare_directory(ctx.label.name)
    repart(
        ctx,
        img,
        partitions,
        hashes,
        uki = ctx.file.uki,
        root = ctx.file.root,
        repart_d = ctx.files.repart_d,
        extras = ctx.files.extras,
        base = ctx.file.base,
        sector_size = ctx.attr.sector_size,
    )
    return [
        DefaultInfo(files = depset([img])),
        ImageInfo(
            hashes = hashes,
            bootable = ctx.file.uki != None,
            partitions = partitions,
            sector_size = ctx.attr.sector_size,
        ),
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
        "repart_d": attr.label_list(allow_files = [".d"], mandatory = True),
        "extras": attr.label_list(allow_files = [".tar"]),
        "sector_size": attr.int(default = 512),
    },
    toolchains = ["//toolchain:mkosi"],
)

def _image_impl(name, visibility, initrds, cmdline, sysexts, uki_modules, uki_firmwares, **kwargs):
    extras = kwargs.pop("extras", None)
    if extras == None:
        extras = []
    if sysexts:
        bundle_sysexts(
            name = name + "_sysexts",
            sysexts = sysexts,
        )
        extras = extras + [":" + name + "_sysexts"]
    partitions(name = name + "_base", extras = extras, **kwargs)
    uki(
        name = name + "_uki",
        visibility = visibility,
        root = kwargs["root"],
        initrds = initrds,
        image = name + "_base",
        cmdline = cmdline,
        modules = uki_modules,
        firmwares = uki_firmwares,
    )
    partitions(
        name = name,
        visibility = visibility,
        uki = name + "_uki",
        base = name + "_base",
        extras = extras,
        **kwargs
    )

image = macro(
    implementation = _image_impl,
    inherit_attrs = partitions,
    attrs = {
        "uki": None,
        "base": None,
        "initrds": attr.label_list(allow_files = [".img"]),
        "sysexts": attr.label_list(allow_files = [".raw"]),
        "cmdline": attr.string_list(default = ["root=tmpfs"]),
        "uki_modules": attr.string_list(default = ["*"]),
        "uki_firmwares": attr.string_list(default = ["*"]),
    },
)
