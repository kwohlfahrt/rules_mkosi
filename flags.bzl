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
    "enable_platform_specific_config": struct(
        command = "common",
        default = True,
        description = "Let the build:macos lines below apply only on macOS hosts.",
    ),
    "experimental_enable_docker_sandbox": struct(
        command = "build:macos",
        default = True,
        description = "On macOS, mkosi actions need a Linux kernel: run them in the Fedora container.",
    ),
    "strategy": [
        struct(
            allow_repeated = True,
            command = "build:macos",
            default = "{}=docker".format(mnemonic),
            description = "Run this rules_mkosi action in the Fedora container on macOS.",
        )
        for mnemonic in MKOSI_MNEMONICS
    ],
}
