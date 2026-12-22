#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${TUNATOOLS_BUILD_DIR:-$ROOT/../.build/TunaTools}"
[[ -f "$ROOT/Sources/Ports.swift" && -f "$ROOT/Sources/Connection.swift" ]] || { printf 'Worker sources are not present yet.\n' >&2; exit 1; }
mkdir -p "$BUILD/window-module-cache"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$BUILD/window-module-cache" \
  "$ROOT/../Shared/GlassChrome.swift" "$ROOT/../Shared/GlassNotice.swift" "$ROOT/Sources/Ports.swift" "$ROOT/Sources/Connection.swift" \
  "$ROOT/Sources/ToolKit.swift" "$ROOT/Sources/Devices.swift" "$ROOT/Sources/Hogs.swift" "$ROOT/Sources/Cleanup.swift" "$ROOT/Sources/Storage.swift" "$ROOT/Sources/Media.swift" \
  "$ROOT/Sources/VideoPromptEngine.swift" "$ROOT/Sources/VideoPromptWindow.swift" "$ROOT/Tests/WindowTests.swift" \
  -o "$BUILD/window-tests"
exec "$BUILD/window-tests"
