#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILDDIR="${BUILD_DIR:-$PWD/build}"
APP="$BUILDDIR/听屿.app"
CONT="$APP/Contents"
mkdir -p "$BUILDDIR" "$CONT"/{MacOS,Resources}
cp Info.plist "$CONT"
cp -R Resources/. "$CONT/Resources/"
cp ThirdParty/{COPYING.LGPLv2.1,NOTICE.txt,FFmpeg-LICENSE.md} "$CONT/Resources/"
if [ ! -f Helpers/ffmpeg ] || [ ! -f Helpers/ffprobe ]; then
    echo "Build the bundled decoders first with ThirdParty/build-codecs.sh." >&2
    exit 1
fi
if [ -f Helpers/ffmpeg ]; then
    for f in ffmpeg ffprobe; do
       mkdir -p "$CONT/Helpers"
       cp Helpers/$f "$CONT/Helpers/"
       codesign --force --sign - "$CONT/Helpers/$f"
    done
fi
archs=(arm64 x86_64)
opt=(-O -whole-module-optimization)
if [ "${1:-}" = "debug" ];then archs=("$(uname -m)"); opt=(-Onone -D DEBUG);fi
if [ "${1:-}" = "test" ];then archs=("$(uname -m)"); opt=(-O -whole-module-optimization -D DEBUG);fi
binaries=()
for arch in "${archs[@]}"; do
    target="$arch-apple-macosx14.0"
    more=()
    if [ -f Source/Audio.c ];then
        clang -target "$target" -O3 -std=gnu11 -c Source/Audio.c -o "$BUILDDIR/$arch.o"
        more+=(-import-objc-header Source/Audio.h "$BUILDDIR/$arch.o")
    fi
    swiftc -target "$target" -swift-version 5 "${opt[@]}" -framework Cocoa -framework CoreAudio -framework AudioToolbox -framework AudioUnit -framework MediaPlayer -framework AVFoundation -framework NetFS Source/*.swift "${more[@]}" -o "$BUILDDIR/Tingyu-$arch"
    binaries+=("$BUILDDIR/Tingyu-$arch")
done
lipo -create "${binaries[@]}" -output "$CONT/MacOS/Tingyu"
# A sync provider may attach FinderInfo to a .app between signing and checking.
# Sign a clean, extensionless bundle and verify it strictly before publishing.
STAGE="$(mktemp -d "$BUILDDIR/.sign.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ditto --norsrc --noextattr "$APP/Contents" "$STAGE/Contents"
codesign --force --sign - "$STAGE"
codesign --verify --deep --strict "$STAGE"
ditto --norsrc --noextattr "$STAGE/Contents" "$APP/Contents"
codesign --verify --deep "$APP"
