"""Rules for building disk images"""

load("//internal:image.bzl", _image = "image", _root = "root")
load("//internal:initrd.bzl", _initrd = "initrd")
load("//internal:uki.bzl", _uki = "uki")
load("//internal:sysext.bzl", _sysext = "sysext")

root = _root
uki = _uki
image = _image
initrd = _initrd
sysext = _sysext
