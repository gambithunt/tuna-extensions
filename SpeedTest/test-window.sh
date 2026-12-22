#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${SPEEDTEST_BUILD_DIR:-$ROOT/../.build/SpeedTest}"
mkdir -p "$BUILD"
xcrun swiftc -swift-version 5 -module-cache-path "$BUILD/module-cache" \
  "$ROOT/Sources/Measurements.swift" "$ROOT/Sources/OoklaSetup.swift" "$ROOT/Sources/SpeedTestModel.swift" \
  "$ROOT/Sources/SpeedTestView.swift" "$ROOT/Sources/SpeedTestWindow.swift" \
  "$ROOT/../Shared/GlassChrome.swift" \
  "$ROOT/Tests/WindowTests.swift" -o "$BUILD/window-tests"
exec "$BUILD/window-tests"
