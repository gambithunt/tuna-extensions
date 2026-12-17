#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${PORTS_BUILD_DIR:-$ROOT/../.build/TunaTools/ports}"
mkdir -p "$BUILD"
xcrun swiftc -swift-version 5 -module-cache-path "$BUILD/module-cache" \
  -framework AppKit -framework SwiftUI \
  "$ROOT/../Shared/GlassChrome.swift" "$ROOT/../Shared/GlassNotice.swift" "$ROOT/Sources/Ports.swift" "$ROOT/Tests/PortsTests.swift" \
  -o "$BUILD/ports-tests"
exec "$BUILD/ports-tests"
