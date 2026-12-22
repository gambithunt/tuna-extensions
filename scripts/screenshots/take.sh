#!/bin/bash
# Retakes the README pictures using invented data. Windows flash up for a few seconds.
# Your terminal needs Screen Recording permission.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HERE="$ROOT/scripts/screenshots"
BUILD="$ROOT/.build/screenshots"
OUT="${1:-$ROOT/docs/images}"
mkdir -p "$BUILD" "$OUT"
FLAGS=(-parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$BUILD/module-cache")

SOURCES=()
for file in "$ROOT"/TunaTools/Sources/*.swift; do
  case "$(basename "$file")" in Extension.swift|PreviewApp.swift) ;; *) SOURCES+=("$file") ;; esac
done
xcrun swiftc "${FLAGS[@]}" "$ROOT"/Shared/*.swift "${SOURCES[@]}" "$HERE/Capture.swift" "$HERE/TunaTools.swift" -o "$BUILD/tunatools" &
FIRST=$!

SOURCES=()
for file in "$ROOT"/SpeedTest/Sources/*.swift; do
  case "$(basename "$file")" in SpeedTestExtension.swift|PreviewApp.swift) ;; *) SOURCES+=("$file") ;; esac
done
xcrun swiftc "${FLAGS[@]}" "$ROOT"/Shared/*.swift "${SOURCES[@]}" "$HERE/Capture.swift" "$HERE/SpeedTest.swift" -o "$BUILD/speedtest"
wait "$FIRST"

"$BUILD/tunatools" "$OUT"
SPEEDTEST_DEFAULTS_SUITE=com.delon.tuna.speedtest.tests "$BUILD/speedtest" "$OUT"
sips --resampleWidth 1200 "$OUT"/*.png >/dev/null
