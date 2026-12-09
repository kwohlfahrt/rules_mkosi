# rules_mkosi

A set of Bazel rules, to build OS images. Inspired by the systemd project's
`mkosi` tool, and leans heavily on systemd features, such as sysexts.

The rule set was designed to build immutable OS images, that can be integrated
with TPM features and extended with sysexts, but is flexible enough to build a
variety of general-purpose images.

## Examples

See `tests/minimal` for a minimal example that builds a bootable OS image. This
can be run with `bazelisk run //tests/minimal:vm`.

See to `tests/vm` for a tested example demonstrating verity partitions, sysexts,
updates, and other features. This can be run with `bazelisk run //tests/vm:vm`.
