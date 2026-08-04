"""Actions for building disk images."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")

def dnf_install(ctx, out, *, pkgs, release, config, repos):
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    cmd = """
        set -eu

        root=$(mktemp -d)
        dnf install --assumeyes --installroot="$root" \
            --config={conf} --releasever={release} --setopt=reposdir={repos} \
            --setopt=install_weak_deps=False \
             {pkgs}

        tar -cf {out} -C "$root" .
    """.format(
        release = release,
        pkgs = " ".join([shell.quote(p) for p in pkgs]),
        conf = config.path,
        repos = ",".join([shell.quote(p) for p in repo_dirs]),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "DnfInstall",
        outputs = [out],
        inputs = repos + [config],
        command = cmd,
        use_default_shell_env = False,
        execution_requirements = {
            "no-cache": "",
            "requires-network": "",
        },
    )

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

def build_initrd(ctx, out, *, root, init = False):
    """Make an initrd-compatible CPIO archive.

    Args:
        ctx: build context
        out: output file location
        root: initrd root filesystem
        init: whether to symlink /init and /etc/initrd-release
    """

    cmds = ["set -eu"]
    if root.is_directory:
        cmds.append("root={root}".format(root = shell.quote(root.path)))
    else:
        cmds.append("""
            root=$(mktemp -d)
            tar -xf {root} -C "$root" .
        """.format(root = shell.quote(root.path)))

    if init:
        cmds.append("""
            [[ -e "$root"/usr/lib/systemd/system ]] || { echo "missing /usr/lib/systemd" >&2; exit 1; }
            ln -sf usr/lib/systemd/systemd "$root"/init
            ln -sf os-release "$root"/etc/initrd-release
        """)

    cmds.append("""
        (cd "$root" && find .) \
            | cpio --create --format=newc --quiet \
                --reproducible --renumber-inodes --owner=0:0 \
                --directory "$root" \
            | zstd > {out}
    """.format(out = shell.quote(out.path)))
    ctx.actions.run_shell(
        mnemonic = "BuildInitrd",
        outputs = [out],
        inputs = [root],
        command = "\n".join(cmds),
        use_default_shell_env = False,
    )

def extract_kernel(ctx, image, modules, *, version, root):
    cmd = """
        set -eu

        mapfile -t VERSIONS < <(tar -tf {root} |
            sed -nE 's#^(\\./)?usr/lib/modules/([^/]+)/vmlinuz$#\\2#p')
        if [[ ${{#VERSIONS[@]}} != 1 ]]; then
            echo "Expected exactly one kernel, found ${{#KERNELS[@]}}" >&2
            exit 1
        fi

        echo "${{VERSIONS[0]}}" > {version}

        MODULES=./usr/lib/modules/${{VERSIONS[0]}}/
        tar -xf {root} "$MODULES"
        find "$MODULES" -xtype l -delete

        mv "$MODULES"/vmlinuz {image}
        mv ./usr {modules}/usr
    """.format(
        root = shell.quote(root.path),
        image = shell.quote(image.path),
        modules = shell.quote(modules.path),
        version = shell.quote(version.path),
    )
    ctx.actions.run_shell(
        mnemonic = "ExtractKernel",
        outputs = [image, version, modules],
        inputs = [root],
        command = cmd,
        use_default_shell_env = False,
    )

def run_ukify(ctx, out, *, kernel, initrds, cmdline):
    cmd = """
        set -eu

        ukify build --output={out} --linux={linux} {initrds} \
            --uname=$(cat {version}) --cmdline={cmdline}
    """.format(
        linux = shell.quote(kernel.image.path),
        version = shell.quote(kernel.version.path),
        initrds = " ".join([
            "--initrd={initrd}".format(initrd = shell.quote(initrd.path))
            for initrd in initrds
        ]),
        cmdline = shell.quote(cmdline),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "Ukify",
        outputs = [out],
        inputs = [kernel.image, kernel.version] + initrds,
        command = cmd,
        use_default_shell_env = False,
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
