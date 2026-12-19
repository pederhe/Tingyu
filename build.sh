#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode="${1:-release}"
if [[ $# -eq 0 && -z "${BUILD_DIR:-}" && -f "$PWD/build/.install-to-applications" ]]; then
    mode=install
fi
case "$mode" in
    release|install|test|debug) ;;
    *) echo "Usage / 用法  ./build.sh [release|install|debug|test]" >&2; exit 2 ;;
esac
# Keep the exclusion on the parent. A copied or installed app stays searchable.
BUILDDIR="${BUILD_DIR:-$PWD/build}/.$mode.noindex"
APP="$BUILDDIR/PhonoCove.app"
# Only package project resources, even if the local tree contains more files.
export COPYFILE_DISABLE=1
./ThirdParty/build-codecs.sh --if-needed
# Build and sign in a private directory, never in the live app.
mkdir -p "$BUILDDIR"
STAGE="$(mktemp -d "$BUILDDIR/.product.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
CONT="$STAGE/Contents"
mkdir -p "$CONT"/{MacOS,Resources,Helpers}
cp Resources/Info.plist "$CONT"
# A tagged release sets its marketing version on the staged copy before signing.
if [[ "$mode" == release && -n "${PHONOCOVE_RELEASE_VERSION:-}" ]]; then
    plutil -replace CFBundleShortVersionString -string "$PHONOCOVE_RELEASE_VERSION" "$CONT/Info.plist"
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
    plutil -replace CFBundleIdentifier -string "app.tingyu.privateplayer.$mode" "$CONT/Info.plist"
    # Keep the unlocalized bundle name in sync with the filename in every mode.
    for lang in en zh-Hans; do
        display="PhonoCove ($mode)"
        if [[ "$lang" == zh-Hans ]]; then
            if [[ "$mode" == test ]]; then display="留声湾测试"; else display="留声湾调试"; fi
        fi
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
copy_demo Afterglow 'Late Summer' Amber
copy_demo 'Still in Bloom' Calla Blue
copy_demo 'Between Tides' 'Distant Shore' Sunset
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
        "$BUILDDIR/$arch.o" "$BUILDDIR/meter-$arch.o" -o "$BUILDDIR/phonocove-$arch"
    binaries+=("$BUILDDIR/phonocove-$arch")
done
lipo -create "${binaries[@]}" -output "$CONT/MacOS/phonocove"
codesign --force --sign - "$STAGE"
codesign --verify --deep --strict "$STAGE"
if [[ "$mode" == install ]]; then
    swift Tools/Install.swift "$STAGE" /Applications
    codesign --verify --deep --strict /Applications/PhonoCove.app
    exit 0
fi
mkdir -p "$APP"
# ditto merges directories. Keep renamed samples from the previous build
# out of the signed bundle when reusing a local build directory.
if [[ -d "$APP/Contents/Resources/Demo" ]]; then
    mv "$APP/Contents/Resources/Demo" "$STAGE/previous-demo"
fi
ditto --norsrc --noextattr "$STAGE/Contents" "$APP/Contents"
codesign --verify --deep --strict "$APP"
