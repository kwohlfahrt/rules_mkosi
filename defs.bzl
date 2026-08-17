"""Rules for building disk images"""

load("//internal:image.bzl", _image = "image")
load("//internal:initrd.bzl", _initrd = "initrd")
load("//internal:root.bzl", _root = "root")
load("//internal:sysext.bzl", _bundle_sysexts = "bundle_sysexts", _sysext = "sysext")
load("//internal:uki.bzl", _uki = "uki")

root = _root
uki = _uki
image = _image
initrd = _initrd
bundle_sysexts = _bundle_sysexts
sysext = _sysext
