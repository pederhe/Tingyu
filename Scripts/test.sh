#!/bin/bash
# Deterministic suites only. No real audio endpoint, network share or app state.
set -euo pipefail
cd "$(dirname "$0")/.."
for suite in Albums Network PlayCounts Recommendations Search DoP DoPHAL DoPPlayback Precision; do
    printf '\n== %s ==\n' "$suite"
    "Tests/$suite/run.sh"
done
printf '\n== Install ==\n'
python3 Tests/Install/test.py
