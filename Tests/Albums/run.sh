#!/bin/bash
# Everything is synthetic, local and temporary. No audio device is opened.
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "$PWD/build-tests.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# Share the file-private parser and index with these regression fixtures.
cat Source/NAS.swift Source/Library.swift Tests/Albums/main.swift > "$scratch/main.swift"
swiftc -swift-version 5 -D NAS_OFFLINE_TEST "$scratch/main.swift" -o "$scratch/check"
"$scratch/check" "$scratch"
