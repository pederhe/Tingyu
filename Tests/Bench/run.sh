#!/bin/bash
# Off-screen app integration test. Passing "silent" also uses an idle DX5 II.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d "$PWD/build-tests.XXXXXXXX")
BUILD_DIR="$tmp/build" ./build.sh test
app="$tmp"/build/听屿.app/Contents/MacOS/Tingyu
export TINGYU_TEST="$tmp/screenshots"
export TINGYU_HOME="$tmp/testUI"
"$app"
RESTORE=1 "$app"
CHECK_SMART=1 "$app"
TINGYU_HOME="$tmp/backup" CHECK_BACKUP=1 "$app"
python3 Tests/Bench/artists.py "$tmp/artists"
TINGYU_HOME="$tmp/artists" CHECK_ARTISTS=4 "$app"
export TINGYU_HOME="$tmp/bench"
if [ -e /Volumes/BenchmarkMusic ]; then echo "A real volume named BenchmarkMusic is mounted. Skipping the simulated library."; exit 0; fi
python3 Tests/Bench/index.py "$TINGYU_HOME"
BENCH=1 "$app"
if [ "${1:-}" = "silent" ]; then
    python3 - "$tmp" <<'PYTHON'
import sys,wave
with wave.open(sys.argv[1]+'/zero.wav','wb') as f:
    f.setparams((2,2,44100,0,'NONE',''))
    f.writeframes(bytes(44100*4*30))
PYTHON
    afconvert -f flac -d flac "$tmp/zero.wav" "$tmp/zero.flac"
    SILENT_TEST="$tmp/zero.flac" "$app"
fi
echo "Test files: $tmp"
