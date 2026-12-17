"""Bazelrc flags that consumers of rules_mkosi need."""

MKOSI_MNEMONICS = [
    "MkosiBundleSysexts",
    "MkosiDnfInstall",
    "MkosiDnfResolve",
    "MkosiDnfMerge",
    "MkosiDnfLockfile",
    "MkosiExtractKernel",
    "MkosiFinishRoot",
    "MkosiFinishInitrd",
    "MkosiFinishSysext",
    "MkosiRepart",
    "MkosiRepartSysext",
    "MkosiUkify",
]

MKOSI_PRESETS = {
    # TODO: once the sandbox works outside of Docker, Linux hosts can run these
    # actions directly, and this is macOS-only again.
    "experimental_enable_docker_sandbox": struct(
        command = "build",
        default = True,
        description = "mkosi actions need a Linux kernel (macOS) and a Fedora-like host: run them in the Fedora container.",
    ),
    "strategy": [
        struct(
            allow_repeated = True,
            command = "build",
            default = "{}=docker".format(mnemonic),
            description = "Run this rules_mkosi action in the Fedora container.",
        )
        for mnemonic in MKOSI_MNEMONICS
    ],
}
