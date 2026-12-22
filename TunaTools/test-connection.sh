#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
BUILD_DIR="${TUNATOOLS_BUILD_DIR:-$ROOT/../.build/TunaTools}/connection-tests"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"
swiftc -O -target "$(uname -m)-apple-macosx26.0" ../Shared/GlassChrome.swift ../Shared/GlassNotice.swift Sources/ToolKit.swift Sources/Devices.swift Sources/Connection.swift Tests/ConnectionTests.swift -o "$BUILD_DIR/connection-tests"
"$BUILD_DIR/connection-tests"
printf '\a'
