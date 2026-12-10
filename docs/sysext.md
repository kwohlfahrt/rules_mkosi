# Sysexts

This document describes the intended usage of `rules_mkosi` with sysexts. See
`tests/vm` for a complete example using these features.

## Base image

The `//:sysext-extra` target is provided to help with the sysext lifecycle, it
is intended to be included in the base root's `extras` attribute.

It includes the services below:
- `sysext-bootstrap.service` - run `systemd-sysupdate` against the current OS
version, to pull in a bundled `.tar` of the required sysexts on first boot. See
the [Updates](#updates) section below.
- `systemd-sysupdate-update.service.d/20-no-cleanup.conf` - disables the default
sysext cleanup, see the [Updates](#updates) section below.
- `sysext-link.service` - link the current OS-version's sysexts from
`/var/lib/extensions.d` into `/run/extensions`.
- `sysext-depmod.service` - re-run `depmod`, to index modules shipped in the
sysext. Requires `/usr` to have an (ephemeral) writable upper layer.
- `sysext.conf` - configures `/usr` with an ephemeral writable upper layer.
- `sysext-ready.target` and `sysext-reload.target` - empty targets, see below.

`IMAGE_ID` and `IMAGE_VERSION` must be specified in the base's `os_release` or
`os_release_flags` attributes for the bootstrap service to function.

## Sysext

Sysexts should follow the patterns below:

- List `sysext-ready.target` in `EXTENSION_RESTART_UNITS` , if they want to
restart services on sysext merge.
  - `sysext-reload.target` can be listed in `EXTENSION_RELOAD_OR_RESTART_UNITS`
- Any services that need to be restarted should be pulled into the respective
target, via `PartOf=sysext-ready.target`. They should also be added to `Wants=`
of `sysext-ready.target`.
  - Ordinary services should also add `After=sysext-ready.target`, to avoid a
  boot-time hang caused by the implicit dependency on `systemd-sysext.service`.
- For `sysext-reload.target`, use `ReloadPropagatedFrom=sysext-reload.target`.
- Sysexts that ship kernel modules should pull in `sysext-depmod.service`.

This protocol provides a single transaction to restart services while respecting
dependency ordering. If they are listed individually in the `EXTENSION_` flags,
systemd runs them in arbitrary order.

## Updates

In addition to sysupdate components to update individual sysexts, the user needs
to provide a transfer in the base image, that fetches a `.tar` containing all
sysexts. This has two purposes: fetching the sysexts on first boot or after
factory reset, and pre-fetching sysexts for the next OS release on upgrade.

The sysexts should be unpacked to `/var/lib/extensions.d/%M_%A/sysext` (and
similarly to `.../confext` for confexts), with each sysext placed at
`{name}.raw`, or `{name}.raw.v/{name}_{version}.raw` if further per-sysext
updates are desired. The `extension_tar` rule can be used to build a bundle with
the correct directory structure, based on the sysext targets' `ext_name` and
`ext_version` attributes.

The native sysext cleanup should be disabled, as the bundled `.tar`'s transfer
tracks the directory that holds sysexts for each OS version. This ensures that
sysexts for each available OS version are retained.
