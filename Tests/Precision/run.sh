#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
python3 - "$scratch" <<'PY'
import sys,random,struct,wave
rng=random.Random(2394)
for bits in [16,24,32]:
    a=(1<<(bits-1))
    values=[-a,a-1,-1,0,1,3]+[rng.randrange(-a,a) for _ in range(10000)]
    p=sys.argv[1]+'/'+str(bits)
    with wave.open(p+'.wav','wb') as f:
        f.setparams((2,bits//8,44100,0,'NONE',''))
        f.writeframes(b''.join(i.to_bytes(bits//8,'little',signed=True) for i in values))
    open(p+'.raw','wb').write(b''.join(struct.pack('<i',i<<(32-bits)) for i in values))
PY
clang -std=gnu11 -Wall -Werror -O2 Tests/Precision/test.c Sources/Audio/Audio.c -framework CoreAudio -framework AudioToolbox -framework CoreFoundation -o "$scratch/check"
cd "$scratch"
for bits in 16 24 32; do
    ./check "$bits.wav" "$bits.raw" "$bits"
    if [[ "$bits" != 32 ]]; then
        afconvert -f flac -d flac "$bits.wav" "$bits.flac"
        ./check "$bits.flac" "$bits.raw" "$bits"
        afconvert -f m4af -d alac "$bits.wav" "$bits.m4a"
        ./check "$bits.m4a" "$bits.raw" "$bits"
    fi
done
