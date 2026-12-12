#!/bin/bash
# Offline only. Mount-table data and the NetFS adapter are replaced at compile time.
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "$PWD/tingyu-network.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
cat Source/NAS.swift Source/Library.swift Tests/Network/main.swift > "$scratch/main.swift"
swiftc -swift-version 5 -D NAS_OFFLINE_TEST "$scratch/main.swift" -o "$scratch/check"
"$scratch/check" "$scratch"
