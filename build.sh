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
    *) echo "Usage / 用法  ./build.sh [release|install|debug|test]" >&2; exit 2 ;;
esac
# Only package project resources, even if the local tree contains more files.
export COPYFILE_DISABLE=1
./ThirdParty/build-codecs.sh --if-needed
# Keep unfinished products out of Spotlight and never build in the live app.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/tingyu-product.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
CONT="$STAGE/Contents"
mkdir -p "$BUILDDIR" "$CONT"/{MacOS,Resources,Helpers}
cp Resources/Info.plist "$CONT"
# A tagged release sets its marketing version on the staged copy before signing.
if [[ "$mode" == release && -n "${TINGYU_RELEASE_VERSION:-}" ]]; then
    plutil -replace CFBundleShortVersionString -string "$TINGYU_RELEASE_VERSION" "$CONT/Info.plist"
fi
for lang in en zh-Hans; do
    mkdir -p "$CONT/Resources/$lang.lproj"
    for table in Localizable InfoPlist; do
        plutil -convert binary1 -o "$CONT/Resources/$lang.lproj/$table.strings" "Resources/$lang.lproj/$table.strings"
    done
done
sources=(Sources/{App,Audio,Library,Playback,UI}/*.swift)
if [[ "$mode" == test || "$mode" == debug ]]; then
    sources+=(Tests/Bench/*.swift)
    name="$(basename "$APP" .app)"
    plutil -replace CFBundleIdentifier -string "app.tingyu.privateplayer.$mode" "$CONT/Info.plist"
    plutil -replace CFBundleDisplayName -string "$name" "$CONT/Info.plist"
    plutil -replace CFBundleName -string "$name" "$CONT/Info.plist"
    for lang in en zh-Hans; do
        display="$name"
        if [[ "$lang" == en ]]; then display="Tingyu ($mode)"; fi
        for key in CFBundleName CFBundleDisplayName; do
            plutil -replace "$key" -string "$display" "$CONT/Resources/$lang.lproj/InfoPlist.strings"
        done
    done
fi
cp Resources/Mist.icns LICENSE ThirdParty/{COPYING.LGPLv2.1,NOTICE.txt,FFmpeg-LICENSE.md} "$CONT/Resources/"
copy_demo() {
    local source="Resources/Demo/$1" target="$CONT/Resources/Demo/$1"
    mkdir -p "$target"
    cp "$source/$2.flac" "$source/cover.jpg" "$target/"
    cp "$source/cover.jpg" "$CONT/Resources/$3.jpg"
}
copy_demo '余温' '迟来的夏天' Amber
copy_demo 'Still in Bloom' Calla Blue
copy_demo '潮汐之间' '远岸' Sunset
for tool in ffmpeg ffprobe; do
    cp ".build/codecs/$tool" "$CONT/Helpers/"
    codesign --force --sign - "$CONT/Helpers/$tool"
done
archs=(arm64 x86_64)
opt=(-O -whole-module-optimization)
if [ "$mode" = debug ];then archs=("$(uname -m)"); opt=(-Onone -D DEBUG);fi
if [ "$mode" = test ];then archs=("$(uname -m)"); opt=(-O -whole-module-optimization -D DEBUG);fi
binaries=()
for arch in "${archs[@]}"; do
    target="$arch-apple-macosx14.0"
    clang -target "$target" -O3 -std=gnu11 -c Sources/Audio/Audio.c -o "$BUILDDIR/$arch.o"
    clang -target "$target" -O3 -std=gnu11 -c Sources/Audio/Meter.c -o "$BUILDDIR/meter-$arch.o"
    swiftc -target "$target" -swift-version 5 "${opt[@]}" \
        -framework Cocoa -framework CoreAudio -framework AudioToolbox -framework AudioUnit \
        -framework MediaPlayer -framework AVFoundation -framework NetFS \
        -import-objc-header Sources/Audio/Audio.h "${sources[@]}" \
        "$BUILDDIR/$arch.o" "$BUILDDIR/meter-$arch.o" -o "$BUILDDIR/Tingyu-$arch"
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
codesign --verify --deep --strict "$APP"
