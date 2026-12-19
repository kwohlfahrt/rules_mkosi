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
    "experimental_enable_docker_sandbox": struct(
        command = "build:macos",
        default = True,
        description = "mkosi actions need a Linux kernel (macOS) and a Fedora-like host: run them in the Fedora container.",
    ),
    "strategy": [
        struct(
            allow_repeated = True,
            command = "build:macos",
            default = "{}=docker".format(mnemonic),
            description = "Run this rules_mkosi action in the Fedora container.",
        )
        for mnemonic in MKOSI_MNEMONICS
    ],
}
