#!/bin/bash
# Offline only. Mount-table data and the NetFS adapter are replaced at compile time.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p "$PWD/.build/tests"
scratch="$(mktemp -d "$PWD/.build/tests/phonocove-network.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
cat Sources/Library/NAS.swift Sources/Library/Library.swift Tests/Network/main.swift > "$scratch/main.swift"
swiftc -D PHONOCOVE_CLI Sources/App/Localization.swift -swift-version 5 -D NAS_OFFLINE_TEST "$scratch/main.swift" -o "$scratch/check"
"$scratch/check" "$scratch"
