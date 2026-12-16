"""Bazelrc flags that consumers of rules_mkosi need."""

MKOSI_MNEMONICS = [
    "MkosiBundleSysexts",
    "MkosiDnfDirInstall",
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
    # TODO: once the toolchain bootstrap no longer needs Fedora's rpm, Linux
    # hosts can run these actions directly, and this is macOS-only again.
    "experimental_enable_docker_sandbox": struct(
        command = "build",
        default = True,
        description = "mkosi actions need a Linux kernel (macOS) and Fedora's rpm (toolchain bootstrap): run them in the Fedora container.",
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
