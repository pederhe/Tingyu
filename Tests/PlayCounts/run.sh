#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir="$(mktemp -d "${TMPDIR:-/tmp}/phonocove-stats.XXXXXXXX")"
trap 'rm -rf "$dir"' EXIT
source=Sources/Playback/PlayCounts.swift
swiftc -swift-version 5 -O "$source" Sources/Playback/Listening.swift Tests/PlayCounts/main.swift -o "$dir/verify"
"$dir/verify"
