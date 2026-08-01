"""Rules for building disk images"""

load("//internal:macros.bzl", _initrd = "initrd")
load("//internal:rules.bzl", _dnf_root = "dnf_root")

dnf_root = _dnf_root
initrd = _initrd
