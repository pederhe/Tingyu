#!/bin/bash
# File reader only. No Core Audio calls or hardware access.
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/tingyu-dop.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -D TINGYU_CLI Sources/App/Localization.swift -swift-version 5 -O Sources/Audio/DoP.swift Tests/DoP/main.swift -o "$scratch/verify"
"$scratch/verify" "$scratch"
