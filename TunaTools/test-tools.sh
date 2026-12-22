#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$(mkdir -p "${TUNATOOLS_BUILD_DIR:-$ROOT/../.build/TunaTools}/tools" && cd "${TUNATOOLS_BUILD_DIR:-$ROOT/../.build/TunaTools}/tools" && pwd)"
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$BUILD/module-cache" \
  "$ROOT"/../Shared/*.swift "$ROOT"/Sources/{ToolKit,Hogs,Cleanup,Storage,Devices,Media}.swift "$ROOT/Tests/ToolsTests.swift" \
  -o "$BUILD/tools-tests"
exec "$BUILD/tools-tests"
