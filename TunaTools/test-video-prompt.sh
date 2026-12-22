#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${TUNATOOLS_BUILD_DIR:-$ROOT/../.build/TunaTools}"
RESOURCES="$ROOT/Dist/TunaToolsExtension.framework/Resources"
if [[ $# != 2 || ! -d "$RESOURCES/VideoPrompt" ]]; then
  printf 'Build the extension, then run %s VIDEO OUTPUT_DIRECTORY\n' "$0" >&2
  exit 1
fi
mkdir -p "$BUILD/video-prompt-test-module-cache"
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$BUILD/video-prompt-test-module-cache" \
  "$ROOT"/../Shared/*.swift "$ROOT"/Sources/{ToolKit,Media,VideoPromptEngine}.swift \
  "$ROOT/Tests/VideoPromptTests.swift" -o "$BUILD/video-prompt-tests"
exec env PATH=/usr/bin:/bin "$BUILD/video-prompt-tests" "$RESOURCES/VideoPrompt" "$1" "$2"
