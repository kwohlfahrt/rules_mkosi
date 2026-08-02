"""Rules for building disk images"""

load("//internal:macros.bzl", _initrd = "initrd", _uki = "uki")
load("//internal:rules.bzl", _dnf_root = "dnf_root", _image = "image")

dnf_root = _dnf_root
uki = _uki
image = _image
initrd = _initrd
