#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILDDIR="${BUILD_DIR:-$PWD/build}"
APP="$BUILDDIR/听屿.app"
mode="${1:-release}"
if [[ $# -eq 0 && -z "${BUILD_DIR:-}" && -f "$PWD/build/.install-to-applications" ]]; then
    mode=install
fi
case "$mode" in
    release|install) ;;
    test) APP="$BUILDDIR/.test.noindex/听屿测试.app" ;;
    debug) APP="$BUILDDIR/.debug.noindex/听屿调试.app" ;;
    *) echo "用法  ./build.sh [release|install|debug|test]" >&2; exit 2 ;;
esac
# Keep unfinished products out of Spotlight and never build in the live app.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/tingyu-product.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
CONT="$STAGE/Contents"
mkdir -p "$BUILDDIR" "$CONT"/{MacOS,Resources}
cp Info.plist "$CONT"
if [[ "$mode" == test || "$mode" == debug ]]; then
    name="$(basename "$APP" .app)"
    plutil -replace CFBundleIdentifier -string "app.tingyu.privateplayer.$mode" "$CONT/Info.plist"
    plutil -replace CFBundleDisplayName -string "$name" "$CONT/Info.plist"
    plutil -replace CFBundleName -string "$name" "$CONT/Info.plist"
fi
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
if [ "$mode" = debug ];then archs=("$(uname -m)"); opt=(-Onone -D DEBUG);fi
if [ "$mode" = test ];then archs=("$(uname -m)"); opt=(-O -whole-module-optimization -D DEBUG);fi
binaries=()
for arch in "${archs[@]}"; do
    target="$arch-apple-macosx14.0"
    more=()
    if [ -f Source/Audio.c ];then
        clang -target "$target" -O3 -std=gnu11 -c Source/Audio.c -o "$BUILDDIR/$arch.o"
        clang -target "$target" -O3 -std=gnu11 -c Source/Meter.c -o "$BUILDDIR/meter-$arch.o"
        more+=(-import-objc-header Source/Audio.h "$BUILDDIR/$arch.o" "$BUILDDIR/meter-$arch.o")
    fi
    swiftc -target "$target" -swift-version 5 "${opt[@]}" -framework Cocoa -framework CoreAudio -framework AudioToolbox -framework AudioUnit -framework MediaPlayer -framework AVFoundation -framework NetFS Source/*.swift "${more[@]}" -o "$BUILDDIR/Tingyu-$arch"
    binaries+=("$BUILDDIR/Tingyu-$arch")
done
lipo -create "${binaries[@]}" -output "$CONT/MacOS/Tingyu"
codesign --force --sign - "$STAGE"
codesign --verify --deep --strict "$STAGE"
if [[ "$mode" == install ]]; then
    swift Tools/Install.swift "$STAGE" /Applications
    codesign --verify --deep --strict /Applications/听屿.app
    exit 0
fi
mkdir -p "$APP"
ditto --norsrc --noextattr "$STAGE/Contents" "$APP/Contents"
codesign --verify --deep "$APP"
