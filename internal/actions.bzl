"""Actions for building disk images."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@bazel_skylib//lib:shell.bzl", "shell")

def dnf_install(ctx, out, *, pkgs, release, config, repos):
    repo_dirs = set([paths.dirname(r.path) for r in repos])
    cmd = """
        set -eu

        root=$(mktemp -d)
        dnf install --assumeyes --installroot="$root" \
            --releasever={release} --config={conf} --setopt=reposdir={repos} \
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

def convert_cpio(ctx, out, *, root):
    cmd = """
        set -eu

        root=$(mktemp -d)
        tar -xf {root} -C "$root" .

        ln -sf usr/lib/systemd/systemd "$root"/init
        ln -sf os-release "$root"/etc/initrd-release

        (cd "$root" && find .) \
            | cpio --create --format=newc --quiet \
                --reproducible --renumber-inodes --owner=0:0 \
                --directory "$root" > {out}
    """.format(
        root = shell.quote(root.path),
        out = shell.quote(out.path),
    )
    ctx.actions.run_shell(
        mnemonic = "ConvertCpio",
        outputs = [out],
        inputs = [root],
        command = cmd,
        use_default_shell_env = False,
    )

def extract_kernel(ctx, out, *, version, root):
    cmd = """
        set -eu

        mapfile -t VERSIONS < <(tar -tf {root} |
            sed -nE 's#^(\\./)?usr/lib/modules/([^/]+)/vmlinuz$#\\2#p')
        if [[ ${{#VERSIONS[@]}} != 1 ]]; then
            echo "Expected exactly one kernel, found ${{#KERNELS[@]}}" >&2
            exit 1
        fi

        echo "${{VERSIONS[0]}}" > {version}
        KERNEL=./usr/lib/modules/${{VERSIONS[0]}}/vmlinuz

        tar -xf {root} "${{KERNEL}}"
        mv "${{KERNEL}}" {out}
    """.format(
        root = shell.quote(root.path),
        out = shell.quote(out.path),
        version = shell.quote(version.path),
    )
    ctx.actions.run_shell(
        mnemonic = "ExtractKernel",
        outputs = [out, version],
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

        mkdir -p "$root"/efi/EFI/BOOT
        cp /usr/lib/systemd/boot/efi/systemd-bootaa64.efi "$root"/efi/EFI/BOOT/BOOTAA64.EFI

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
