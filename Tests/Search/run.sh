#!/bin/bash
# No user files, network or playback engine. Uses generated tracks only.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/phonocove-search.XXXXXXXX")"
trap 'if [ -f "$tmp/check" ]; then unlink "$tmp/check"; fi; rmdir "$tmp"' EXIT
swiftc -swift-version 5 -O -whole-module-optimization Sources/Library/SearchIndex.swift Sources/Library/ArtistIndex.swift Tests/Search/main.swift -o "$tmp/check"
"$tmp/check"
