#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/Dist/Tuna Skin Mock.app"
mkdir -p "$APP/Contents/MacOS" "$ROOT/../../.build/SkinMock"
xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx26.0" -module-cache-path "$ROOT/../../.build/SkinMock/module-cache" -O -module-name SkinMock "$ROOT"/Sources/*.swift "$ROOT/../Sources/SkinStyle.swift" "$ROOT/../Sources/Aurora.swift" -o "$APP/Contents/MacOS/SkinMock"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.delon.tuna.skinmock</string><key>CFBundleName</key><string>Tuna Skin Mock</string><key>CFBundleExecutable</key><string>SkinMock</string><key>CFBundlePackageType</key><string>APPL</string><key>LSMinimumSystemVersion</key><string>26.0</string><key>NSHighResolutionCapable</key><true/></dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$APP"
printf 'Built %s\n' "$APP"
