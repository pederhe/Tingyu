#!/bin/bash
# Everything is synthetic, local and temporary. No audio device is opened.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p "$PWD/.build/tests"
scratch="$(mktemp -d "$PWD/.build/tests/albums.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
# Share the file-private parser and index with these regression fixtures.
cat Sources/Library/NAS.swift Sources/Library/Library.swift Tests/Albums/main.swift > "$scratch/main.swift"
swiftc -D PHONOCOVE_CLI Sources/App/Localization.swift -swift-version 5 -D NAS_OFFLINE_TEST "$scratch/main.swift" -o "$scratch/check"
"$scratch/check" "$scratch"
