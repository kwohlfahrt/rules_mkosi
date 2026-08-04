"""Rules for building disk images"""

load("//internal:initrd.bzl", _initrd = "initrd")
load("//internal:image.bzl", _dnf_root = "dnf_root", _image = "image")
load("//internal:uki.bzl", _uki = "uki")

dnf_root = _dnf_root
uki = _uki
image = _image
initrd = _initrd
