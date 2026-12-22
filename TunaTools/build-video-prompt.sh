#!/bin/bash
set -euo pipefail
CACHE="$1"
RESOURCES="$2"
mkdir -p "$CACHE" "$RESOURCES/VideoPrompt"
CACHE="$(cd "$CACHE" && pwd)"
OUTPUT="$RESOURCES/VideoPrompt"
JOBS="${VIDEO_PROMPT_JOBS:-$(sysctl -n hw.ncpu)}"
export MACOSX_DEPLOYMENT_TARGET=26.0
SDK="$(xcrun --show-sdk-path)"

verify() {
  [[ -f "$1" ]] && printf '%s  %s\n' "$2" "$1" | shasum -a 256 --check --status
}

fetch() {
  local file="$1" checksum="$2" url="$3"
  if verify "$file" "$checksum"; then return; fi
  curl --fail --location --retry 2 --silent --show-error "$url" --output "$file.download"
  if ! verify "$file.download" "$checksum"; then
    rm -f "$file.download"
    printf 'Checksum mismatch for %s\n' "$url" >&2
    return 1
  fi
  mv "$file.download" "$file"
}

FFMPEG=8.0.1
FFMPEG_HASH=05ee0b03119b45c0bdb4df654b96802e909e0a752f72e4fe3794f487229e5a41
FFMPEG_ARCHIVE="$CACHE/ffmpeg-$FFMPEG.tar.xz"
FFMPEG_SOURCE="$CACHE/ffmpeg-$FFMPEG"
FFMPEG_BUILD="$CACHE/ffmpeg-$FFMPEG-build"
fetch "$FFMPEG_ARCHIVE" "$FFMPEG_HASH" "https://ffmpeg.org/releases/ffmpeg-$FFMPEG.tar.xz"
if [[ ! -f "$FFMPEG_SOURCE/configure" ]]; then
  tar -xf "$FFMPEG_ARCHIVE" -C "$CACHE"
fi
mkdir -p "$FFMPEG_BUILD"
(
  cd "$FFMPEG_BUILD"
  if [[ ! -f config.h ]]; then
    "$FFMPEG_SOURCE/configure" --cc="$(xcrun --find clang)" --sysroot="$SDK" \
      --host-cflags="-isysroot $SDK" --host-ldflags="-isysroot $SDK" --disable-autodetect \
      --disable-shared --enable-static --disable-doc --disable-debug --disable-ffplay \
      --disable-network --disable-protocols --enable-protocol=file,pipe \
      --disable-encoders --enable-encoder=mjpeg,pcm_s16le,rawvideo,wrapped_avframe \
      --disable-muxers --enable-muxer=image2,rawvideo,wav,null \
      --disable-filters --enable-filter=aformat,anull,aresample,atrim,format,fps,null,scale,transpose,trim,hflip,vflip,rotate \
      --enable-zlib --enable-bzlib > "$CACHE/ffmpeg-configure.log" 2>&1 || { cat "$CACHE/ffmpeg-configure.log"; exit 1; }
  fi
  make -j "$JOBS" ffmpeg ffprobe > "$CACHE/ffmpeg-build.log" 2>&1 || { tail -60 "$CACHE/ffmpeg-build.log"; exit 1; }
)

WHISPER=1.9.6
WHISPER_HASH=7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
WHISPER_ARCHIVE="$CACHE/whisper-v$WHISPER.tar.gz"
WHISPER_SOURCE="$CACHE/whisper.cpp-$WHISPER"
WHISPER_BUILD="$CACHE/whisper-$WHISPER-build"
fetch "$WHISPER_ARCHIVE" "$WHISPER_HASH" "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v$WHISPER"
if [[ ! -f "$WHISPER_SOURCE/CMakeLists.txt" ]]; then
  tar -xf "$WHISPER_ARCHIVE" -C "$CACHE"
fi
cmake -S "$WHISPER_SOURCE" -B "$WHISPER_BUILD" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF \
  -DGGML_BACKEND_DL=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_OPENMP=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF > "$CACHE/whisper-configure.log" 2>&1 ||
  { cat "$CACHE/whisper-configure.log"; exit 1; }
cmake --build "$WHISPER_BUILD" --target whisper-cli -j "$JOBS" > "$CACHE/whisper-build.log" 2>&1 ||
  { tail -60 "$CACHE/whisper-build.log"; exit 1; }

MODEL=ggml-base.en.bin
MODEL_HASH=a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002
LOCAL_MODEL="${VIDEO_PROMPT_MODEL:-$HOME/Library/Application Support/vid2prompt/models/$MODEL}"
if ! verify "$CACHE/$MODEL" "$MODEL_HASH" && verify "$LOCAL_MODEL" "$MODEL_HASH"; then
  cp "$LOCAL_MODEL" "$CACHE/$MODEL"
fi
fetch "$CACHE/$MODEL" "$MODEL_HASH" "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$MODEL"

install -m 755 "$FFMPEG_BUILD/ffmpeg" "$FFMPEG_BUILD/ffprobe" "$WHISPER_BUILD/bin/whisper-cli" "$OUTPUT/"
install -m 644 "$CACHE/$MODEL" "$OUTPUT/$MODEL"
install -m 644 "$FFMPEG_SOURCE/COPYING.LGPLv2.1" "$OUTPUT/FFmpeg-LGPL-2.1.txt"
install -m 644 "$WHISPER_SOURCE/LICENSE" "$OUTPUT/Whisper-MIT.txt"
for executable in ffmpeg ffprobe whisper-cli; do
  otool -L "$OUTPUT/$executable" | awk 'NR > 1 && $1 !~ /^\/(usr\/lib|System\/Library)\// {print; bad=1} END {exit bad}' ||
    { printf 'Unexpected dynamic dependency in %s\n' "$executable" >&2; exit 1; }
  codesign --force --sign - --timestamp=none "$OUTPUT/$executable"
done
