"""Rules for building disk images.

An `@rules_mkosi//:sysext-extra` target is provided with useful systemd service
definitions to help with the sysext lifecycle, this can be included in the base
root's `extras` attribute.
"""

load("//internal:dnf.bzl", _locked_rpms = "locked_rpms")
load("//internal:image.bzl", _image = "image")
load("//internal:initrd.bzl", _initrd = "initrd")
load("//internal:root.bzl", _root = "root")
load("//internal:sysext.bzl", _sysext = "sysext", _sysext_tar = "sysext_tar")
load("//internal:sysupdate.bzl", _sysupdate_server = "sysupdate_server")
load("//internal:uki.bzl", _uki = "uki")
load("//internal:vm.bzl", _vm = "vm", _vm_test = "vm_test")
load("//toolchain:tools.bzl", _rpm_toolchain = "rpm_toolchain")

root = _root
uki = _uki
image = _image
initrd = _initrd
sysext = _sysext
sysext_tar = _sysext_tar
vm = _vm
vm_test = _vm_test
locked_rpms = _locked_rpms
rpm_toolchain = _rpm_toolchain
sysupdate_server = _sysupdate_server
