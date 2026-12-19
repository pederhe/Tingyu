#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/phonocove-localization.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
plutil -lint Resources/Info.plist Resources/*.lproj/*.strings
python3 Tests/Localization/check.py
swiftc -swift-version 5 -D PHONOCOVE_CLI Sources/App/Localization.swift Tests/Localization/main.swift -o "$scratch/check"
EXPECTED_LANGUAGE=en "$scratch/check" -AppleLanguages '(en-US)'
EXPECTED_LANGUAGE=zh-Hans "$scratch/check" -AppleLanguages '(zh-Hans-CN)'
EXPECTED_LANGUAGE=en "$scratch/check" -AppleLanguages '(fr-FR,zh-Hans)'
