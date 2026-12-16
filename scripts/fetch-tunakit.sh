#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK_DIR="$ROOT/sdk"
SDK_BUNDLE="$SDK_DIR/TunaKit.xcframework"
FRAMEWORK_DIR="$SDK_BUNDLE/macos-arm64_x86_64/TunaKit.framework"

if [[ -d "$FRAMEWORK_DIR" ]]; then
  printf 'TunaKit SDK already present at %s\n' "$SDK_BUNDLE"
  exit 0
fi

URL='https://github.com/tunaformac/TunaKit/releases/download/v1.25.0/TunaKit-1.25.0.xcframework.zip'
SHA256='b5e2f0194da7c98fe40b2aa106abc01c9e89a3cf45f6c599e1b6c8b71146ba53'
ZIP="$SDK_DIR/TunaKit.zip"

mkdir -p "$SDK_DIR"

if [[ -n "${TUNAKIT_ZIP:-}" ]]; then
  ZIP_SOURCE="$TUNAKIT_ZIP"
  if [[ ! -f "$ZIP_SOURCE" ]]; then
    printf 'TUNAKIT_ZIP does not exist: %s\n' "$ZIP_SOURCE" >&2
    exit 1
  fi
  ZIP="$ZIP_SOURCE"
else
  if [[ ! -f "$ZIP" ]]; then
    printf 'Downloading TunaKit 1.25.0 from %s\n' "$URL"
    curl -fL --retry 2 "$URL" -o "$ZIP"
  fi
  ZIP_SOURCE="$ZIP"
fi

printf '%s  %s\n' "$SHA256" "$ZIP_SOURCE" | shasum -a 256 -c -

rm -rf "$SDK_BUNDLE"
ditto -x -k "$ZIP_SOURCE" "$SDK_DIR"

[[ -d "$FRAMEWORK_DIR" ]] || {
  printf 'TunaKit extraction did not produce %s\n' "$FRAMEWORK_DIR" >&2
  exit 1
}
printf 'TunaKit SDK ready at %s\n' "$SDK_BUNDLE"
