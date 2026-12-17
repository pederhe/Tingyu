#!/bin/bash
# Build both standalone programs from an unmodified, pinned FFmpeg release.
set -euo pipefail
cd "$(dirname "$0")/.."
release=ffmpeg-9.1
sha=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
archive=${FFMPEG_ARCHIVE:-"$PWD/.build/downloads/$release.tar.xz"}
cache="$PWD/.build/codecs"
mkdir -p "$cache" .build/downloads
if [[ ${1:-} == --if-needed && -x "$cache/ffmpeg" && -x "$cache/ffprobe" && -f "$cache/checksums" ]] &&
    shasum -a 256 -c "$cache/checksums" >/dev/null 2>&1; then
    exit 0
fi

work=${FFBUILD_DIR:-${TMPDIR:-/tmp}}
mkdir -p "$work"
d="$(mktemp -d "$work/tingyu-codecs.XXXXXXXX")"
d="$(cd "$d" && pwd)"
trap 'rm -rf "$d"' EXIT
verify_archive() {
    [[ "$(shasum -a 256 < "$1" | cut -d ' ' -f 1)" == "$sha" ]] || {
        echo "FFmpeg source checksum mismatch. Refusing to extract." >&2
        exit 1
    }
}
if [[ ! -f "$archive" && -z "${FFMPEG_ARCHIVE:-}" ]]; then
    curl --fail --location --proto '=https' --proto-redir '=https' --retry 3 \
        "https://ffmpeg.org/releases/$release.tar.xz" -o "$d/download"
    verify_archive "$d/download"
    mv "$d/download" "$archive"
fi
[[ -f "$archive" ]] || { echo "FFmpeg source archive not found." >&2; exit 1; }
verify_archive "$archive"
echo "Building $release for arm64 and x86_64…"
tar -xf "$archive" -C "$d"
cmp ThirdParty/COPYING.LGPLv2.1 "$d/$release/COPYING.LGPLv2.1"
cmp ThirdParty/FFmpeg-LICENSE.md "$d/$release/LICENSE.md"
export MACOSX_DEPLOYMENT_TARGET=13.0
buildtarget() {
  local arch=$1 name=$1
  if [ "$arch" = arm64 ]; then name=aarch64; fi
  local flag="-arch $arch -mmacosx-version-min=13.0"
  mkdir -p "$d/$arch"
  cd "$d/$arch"
  "../$release/configure" \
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
status=0
wait "$p1" || { tail -40 "$d/arm64.log"; status=1; }
wait "$p2" || { tail -40 "$d/x86_64.log"; status=1; }
[[ $status == 0 ]] || exit "$status"
for name in ffmpeg ffprobe; do
  lipo -create "$d/arm64/$name" "$d/x86_64/$name" -output "$d/$name"
  codesign --force --sign - --timestamp=none "$d/$name"
  mv "$d/$name" "$cache/$name"
done
shasum -a 256 ThirdParty/build-codecs.sh .build/codecs/{ffmpeg,ffprobe} > "$cache/checksums"
