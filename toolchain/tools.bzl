"""mkosi toolchain rules."""

load("//:providers.bzl", "RpmsInfo")

def _rpm_toolchain_impl(ctx):
    """Extrack packages from RPMs.

    Unlike `dnf_install`, this extracts to a plain dir, to avoid an expensive
    unpack before every tool call.
    """

    tar_tc = ctx.exec_groups["tar"].toolchains["@tar.bzl//tar/toolchain:type"]
    rpms = ctx.attr.rpms[DefaultInfo].files
    out = ctx.actions.declare_directory(ctx.label.name + "/root")

    args = ctx.actions.args()
    args.add("--out", out.path)
    args.add_all(rpms)
    ctx.actions.run(
        mnemonic = "MkosiDnfDirInstall",
        executable = ctx.file._install_script,
        arguments = [args],
        outputs = [out],
        inputs = rpms,
        tools = tar_tc.default.files,
        env = {"TAR": tar_tc.tarinfo.binary.path},
        exec_group = "tar",
    )

    sandbox = ctx.actions.declare_file(ctx.label.name + "/sandbox")
    ctx.actions.expand_template(
        template = ctx.file._template,
        output = sandbox,
        substitutions = {
            "{TOOLSTREE}": out.path,
            "{SUPPRESS_CHOWN}": ctx.file._suppress_chown.path,
        },
        is_executable = True,
    )

    return [platform_common.ToolchainInfo(
        sandbox = sandbox,
        files = depset([out, sandbox, ctx.file._suppress_chown]),
        # For every action that runs `sandbox`: it needs to be root to mount the
        # tools. Only `linux-sandbox` understands this.
        execution_requirements = {"requires-fakeroot": ""},
    )]

rpm_toolchain = rule(
    implementation = _rpm_toolchain_impl,
    doc = "Set up a toolchain from RPM packages.",
    attrs = {
        "rpms": attr.label(allow_files = [".rpm"], providers = [RpmsInfo], cfg = "exec"),
        "_template": attr.label(allow_single_file = True, default = ":sandbox"),
        "_suppress_chown": attr.label(allow_single_file = [".py"], default = ":suppress_chown.py"),
        "_install_script": attr.label(default = ":install.sh", allow_single_file = [".sh"]),
    },
    # Selects the exec platform for `rpms`. They are unpacked in the `tar` group,
    # which needs no container.
    exec_compatible_with = ["//platforms:dnf"],
    exec_groups = {
        "tar": exec_group(toolchains = ["@tar.bzl//tar/toolchain:type"]),
    },
)
