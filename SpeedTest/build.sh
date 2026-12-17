#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${SPEEDTEST_BUILD_DIR:-$ROOT/../.build/SpeedTest}"
SDK_PARENT="${TUNAKIT_FRAMEWORK_DIR:-$ROOT/../sdk/TunaKit.xcframework/macos-arm64_x86_64}"
mkdir -p "$BUILD" "$ROOT/Dist"
if [[ ! -d "$SDK_PARENT/TunaKit.framework/Modules" && -x "$ROOT/../scripts/fetch-tunakit.sh" ]]; then
  "$ROOT/../scripts/fetch-tunakit.sh"
fi
[[ -d "$SDK_PARENT/TunaKit.framework/Modules" ]] || {
  printf 'Missing TunaKit SDK at %s\n' "$SDK_PARENT" >&2
  printf 'Set TUNAKIT_FRAMEWORK_DIR or provide sdk/TunaKit.xcframework via scripts/fetch-tunakit.sh.\n' >&2
  exit 1
}
ARCH="$(uname -m)"
COMMON=("$ROOT/../Shared/GlassChrome.swift" "$ROOT/Sources/Measurements.swift" "$ROOT/Sources/OoklaSetup.swift" "$ROOT/Sources/SpeedTestModel.swift" "$ROOT/Sources/SpeedTestView.swift" "$ROOT/Sources/SpeedTestWindow.swift")
FLAGS=(-swift-version 5 -target "$ARCH-apple-macosx26.0" -module-cache-path "$BUILD/module-cache" -O)
FRAMEWORK="$ROOT/Dist/SpeedTestExtension.framework"
mkdir -p "$FRAMEWORK/Versions/A/Resources"
xcrun swiftc "${FLAGS[@]}" -emit-library -module-name SpeedTestExtension \
  -F "$SDK_PARENT" -framework TunaKit -Xlinker -install_name -Xlinker '@rpath/SpeedTestExtension.framework/Versions/A/SpeedTestExtension' \
  "${COMMON[@]}" "$ROOT/Sources/SpeedTestExtension.swift" -o "$FRAMEWORK/Versions/A/SpeedTestExtension"
cat > "$FRAMEWORK/Versions/A/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.delon.tuna.speedtest</string>
<key>CFBundleName</key><string>SpeedTestExtension</string>
<key>CFBundleExecutable</key><string>SpeedTestExtension</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>0.1.3</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSPrincipalClass</key><string>SpeedTestExtension.SpeedTestExtension</string>
</dict></plist>
PLIST
ln -sfn A "$FRAMEWORK/Versions/Current"
ln -sfn Versions/Current/SpeedTestExtension "$FRAMEWORK/SpeedTestExtension"
ln -sfn Versions/Current/Resources "$FRAMEWORK/Resources"
codesign --force --sign - --timestamp=none "$FRAMEWORK"
APP="$ROOT/Dist/Speed Test.app"
mkdir -p "$APP/Contents/MacOS"
xcrun swiftc "${FLAGS[@]}" -module-name SpeedTestPreview "${COMMON[@]}" "$ROOT/Sources/PreviewApp.swift" -o "$APP/Contents/MacOS/SpeedTest"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.delon.speedtest.preview</string>
<key>CFBundleName</key><string>Speed Test</string>
<key>CFBundleExecutable</key><string>SpeedTest</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.3</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$APP"
xcrun swiftc -swift-version 5 -module-cache-path "$BUILD/module-cache" "$ROOT/Sources/Measurements.swift" "$ROOT/Tests/ParserTests.swift" -o "$BUILD/parser-tests"
"$BUILD/parser-tests"
xcrun swiftc -swift-version 5 -module-cache-path "$BUILD/module-cache" "$ROOT/Sources/OoklaSetup.swift" "$ROOT/Tests/OoklaSetupTests.swift" -o "$BUILD/ookla-setup-tests"
"$BUILD/ookla-setup-tests"
xcrun swiftc -swift-version 5 -module-cache-path "$BUILD/module-cache" "$ROOT/Sources/Measurements.swift" "$ROOT/Sources/OoklaSetup.swift" "$ROOT/Sources/SpeedTestModel.swift" "$ROOT/Tests/ModelTests.swift" -o "$BUILD/model-tests"
SPEEDTEST_DEFAULTS_SUITE=com.delon.tuna.speedtest.tests "$BUILD/model-tests"; defaults delete com.delon.tuna.speedtest.tests >/dev/null 2>&1 || true
RUNTIME_FRAMEWORKS="${TUNA_RUNTIME_FRAMEWORK_DIR:-/Applications/Tuna.app/Contents/Frameworks}"
if [[ ! -d "$RUNTIME_FRAMEWORKS/TunaKit.framework" ]]; then RUNTIME_FRAMEWORKS="$SDK_PARENT"; fi
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path "$BUILD/module-cache" \
  -F "$SDK_PARENT" -framework TunaKit -Xlinker -rpath -Xlinker "$RUNTIME_FRAMEWORKS" \
  "$ROOT/Tests/ExtensionLoadTests.swift" -o "$BUILD/extension-load-tests"
"$BUILD/extension-load-tests" "$FRAMEWORK"
printf 'Built native app and Tuna extension in %s/Dist\n' "$ROOT"
