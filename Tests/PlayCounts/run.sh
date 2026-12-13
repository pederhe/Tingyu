#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir="$(mktemp -d "${TMPDIR:-/tmp}/tingyu-stats.XXXXXXXX")"
trap 'rm -rf "$dir"' EXIT
source=Source/PlayCounts.swift
if [[ ! -f "$source" ]]; then source=PlayCounts.swift; fi
swiftc -swift-version 5 -O "$source" Tests/PlayCounts/main.swift -o "$dir/verify"
"$dir/verify"
