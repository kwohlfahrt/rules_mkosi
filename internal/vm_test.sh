#!/usr/bin/env bash
# Boot a VM, and compare the result output to the expected content.
#
# Usage: vm_test.sh VM_SH EXPECTED [vm.sh options] -- [extra qemu args]

set -eu

VM_SH="$1"
EXPECTED="$2"
shift 2

RESULT=$(mktemp "$TEST_TMPDIR"/result.XXXXXX)

set +e
"$VM_SH" "$@" \
  -device virtio-serial \
  -chardev "file,id=result,path=$RESULT" \
  -device virtserialport,chardev=result,name=test.result
STATUS=$?
set -e

diff --unified "$EXPECTED" "$RESULT"
exit $STATUS
