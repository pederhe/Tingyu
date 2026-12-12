#!/bin/bash
# Offline simulation only. No Core Audio device is opened or changed.
set -euo pipefail
cd "$(dirname "$0")"
dir=$(mktemp -d "./offline.XXXXXXXX")
trap 'rm -f "$dir/dop-test"; rmdir "$dir"' EXIT
clang -std=gnu11 -Wall -Wextra -Werror -O2 test.c -framework CoreAudio -framework AudioToolbox -framework CoreFoundation -o "$dir/dop-test"
"$dir/dop-test"
