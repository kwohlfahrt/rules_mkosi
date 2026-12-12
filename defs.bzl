"""Rules for building disk images.

A `//:sysext-extra` target is provided to help with the sysext lifecycle. See
`docs/sysexts.md` for details.
"""

load("//internal:dnf.bzl", _locked_rpms = "locked_rpms")
load("//internal:image.bzl", _image = "image")
load("//internal:initrd.bzl", _initrd = "initrd")
load("//internal:root.bzl", _root = "root")
load("//internal:sysext.bzl", _extension = "extension", _extension_root = "extension_root")
load("//internal:sysupdate.bzl", _extension_tar = "extension_tar", _sysupdate_server = "sysupdate_server", _sysupdate_bundle = "sysupdate_bundle")
load("//internal:uki.bzl", _uki = "uki")
load("//internal:vm.bzl", _vm = "vm", _vm_test = "vm_test")
load("//toolchain:tools.bzl", _rpm_toolchain = "rpm_toolchain")

root = _root
uki = _uki
image = _image
initrd = _initrd
extension = _extension
extension_root = _extension_root
extension_tar = _extension_tar
vm = _vm
vm_test = _vm_test
locked_rpms = _locked_rpms
rpm_toolchain = _rpm_toolchain
sysupdate_server = _sysupdate_server
sysupdate_bundle = _sysupdate_bundle
