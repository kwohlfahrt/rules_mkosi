#!/bin/bash

set -eu

tar -tf "$1" | grep usr/lib/systemd
