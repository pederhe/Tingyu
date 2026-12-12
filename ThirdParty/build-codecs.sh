#!/bin/bash
# Rebuild the two standalone programs using the unmodified FFmpeg release.
# Run on macOS with Apple command line tools and an SDK containing both architectures.
set -euo pipefail
cd "$(dirname "$0")"
src=$PWD
release=ffmpeg-9.1
archive="$release.tar.xz"
echo "1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433  $archive" | shasum -a 256 -c -
d=${FFBUILD_DIR:-"$src/../../ffbuild"}
mkdir -p "$d" ../Helpers
d=$(cd "$d" && pwd)
tar -xf "$archive" -C "$d"
cp "$d/$release/COPYING.LGPLv2.1" "$src/COPYING.LGPLv2.1"
export MACOSX_DEPLOYMENT_TARGET=13.0
buildtarget() {
  local arch=$1 name=$1
  if [ "$arch" = arm64 ]; then name=aarch64; fi
  local flag="-arch $arch -mmacosx-version-min=13.0"
  mkdir -p "$d/$arch"
  cd "$d/$arch"
  "$d/$release/configure" \
    --arch="$name" --target-os=darwin --enable-cross-compile \
    --cc=clang --cxx=clang++ --objcc=clang --ar=ar --ranlib=ranlib --strip=strip \
    --extra-cflags="$flag" --extra-ldflags="$flag -Wl,-dead_strip" \
    --disable-x86asm --disable-autodetect --disable-debug --disable-doc --disable-network \
    --disable-ffplay --disable-avdevice --disable-swscale --disable-everything \
    --enable-static --enable-small --enable-ffmpeg --enable-ffprobe --enable-swresample \
    --enable-protocol=file,pipe --enable-decoder=ape,dsd_lsbf,dsd_lsbf_planar,dsd_msbf,dsd_msbf_planar,dst \
    --enable-demuxer=ape,dsf,iff --enable-encoder=pcm_f32le --enable-muxer=pcm_f32le \
    --enable-filter=aresample,aformat --disable-stripping
  make -j "${JOBS_PER_ARCH:-4}" ffmpeg ffprobe
  strip -x ffmpeg ffprobe
}
buildtarget arm64 >"$d/arm64.log" 2>&1 &
p1=$!
buildtarget x86_64 >"$d/x86_64.log" 2>&1 &
p2=$!
wait "$p1" || { tail -40 "$d/arm64.log"; exit 1; }
wait "$p2" || { tail -40 "$d/x86_64.log"; exit 1; }
for name in ffmpeg ffprobe; do
  lipo -create "$d/arm64/$name" "$d/x86_64/$name" -output "../Helpers/$name"
  codesign --force --sign - --timestamp=none "../Helpers/$name"
  file "../Helpers/$name"
done
