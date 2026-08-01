#!/bin/bash

set -xeu

for arg in "$@"; do
    case $arg in
        *.tar) tar -tf "$arg" | grep ^./usr/lib/systemd;;
        *.img) cpio -it < "$arg" | grep ^usr/lib/systemd;;
        *) echo "Unexpected argument '$arg'!" >&2; exit 1;;
    esac
done
