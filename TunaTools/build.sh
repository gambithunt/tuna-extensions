#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${TUNATOOLS_BUILD_DIR:-$ROOT/../.build/TunaTools}"
SDK_PARENT="${TUNAKIT_FRAMEWORK_DIR:-$ROOT/../sdk/TunaKit.xcframework/macos-arm64_x86_64}"
FRAMEWORK="$ROOT/Dist/TunaToolsExtension.framework"

for file in "$ROOT/Sources/Ports.swift" "$ROOT/Sources/Connection.swift" "$ROOT/Sources/Extension.swift" \
            "$ROOT/Tests/ExtensionLoadTests.swift" "$ROOT/Tests/WindowTests.swift"; do
  [[ -f "$file" ]] || { printf 'Missing worker/integration file: %s\n' "$file" >&2; exit 1; }
done
if [[ ! -d "$SDK_PARENT/TunaKit.framework/Modules" && -x "$ROOT/../scripts/fetch-tunakit.sh" ]]; then
  "$ROOT/../scripts/fetch-tunakit.sh"
fi
[[ -d "$SDK_PARENT/TunaKit.framework/Modules" ]] || {
  printf 'Missing TunaKit SDK at %s\n' "$SDK_PARENT" >&2
  printf 'Set TUNAKIT_FRAMEWORK_DIR or provide sdk/TunaKit.xcframework via scripts/fetch-tunakit.sh.\n' >&2
  exit 1
}

rm -rf "$FRAMEWORK"
mkdir -p "$BUILD" "$BUILD/module-cache-extension" "$BUILD/module-cache-tests" "$ROOT/Dist" "$FRAMEWORK/Versions/A/Resources"
ARCH="$(uname -m)"
COMMON=("$ROOT/../Shared/GlassChrome.swift" "$ROOT/../Shared/GlassNotice.swift" "$ROOT/Sources/Ports.swift" "$ROOT/Sources/Connection.swift")
EXTENSION_SOURCES=("${COMMON[@]}" "$ROOT/Sources/Extension.swift")
FLAGS=(-swift-version 5 -target "$ARCH-apple-macosx26.0" -O)
EXTENSION_FLAGS=("${FLAGS[@]}" -module-cache-path "$BUILD/module-cache-extension")
TEST_FLAGS=("${FLAGS[@]}" -module-cache-path "$BUILD/module-cache-tests")

xcrun swiftc "${EXTENSION_FLAGS[@]}" -parse-as-library -emit-library -module-name TunaToolsExtension \
  -F "$SDK_PARENT" -framework TunaKit \
  -Xlinker -install_name -Xlinker '@rpath/TunaToolsExtension.framework/Versions/A/TunaToolsExtension' \
  "${EXTENSION_SOURCES[@]}" -o "$FRAMEWORK/Versions/A/TunaToolsExtension"
cat > "$FRAMEWORK/Versions/A/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.delon.tuna.tools</string>
<key>CFBundleName</key><string>TunaToolsExtension</string>
<key>CFBundleExecutable</key><string>TunaToolsExtension</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSPrincipalClass</key><string>TunaToolsExtension.TunaToolsExtension</string>
</dict></plist>
PLIST
ln -sfn A "$FRAMEWORK/Versions/Current"
ln -sfn Versions/Current/TunaToolsExtension "$FRAMEWORK/TunaToolsExtension"
ln -sfn Versions/Current/Resources "$FRAMEWORK/Resources"
codesign --force --sign - --timestamp=none "$FRAMEWORK"
codesign --verify --deep --strict "$FRAMEWORK"

RUNTIME="${TUNA_RUNTIME_FRAMEWORK_DIR:-/Applications/Tuna.app/Contents/Frameworks}"
[[ -d "$RUNTIME/TunaKit.framework" ]] || RUNTIME="$SDK_PARENT"
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path "$BUILD/module-cache-tests" \
  -F "$SDK_PARENT" -framework TunaKit -Xlinker -rpath -Xlinker "$RUNTIME" \
  "$ROOT/Tests/ExtensionLoadTests.swift" -o "$BUILD/extension-load-tests"
"$BUILD/extension-load-tests" "$FRAMEWORK"

PREVIEW_APP="$ROOT/Dist/TunaTools Preview.app"
rm -rf "$PREVIEW_APP"
mkdir -p "$PREVIEW_APP/Contents/MacOS"
xcrun swiftc "${TEST_FLAGS[@]}" -module-name TunaToolsPreview "${COMMON[@]}" "$ROOT/Sources/PreviewApp.swift" \
  -o "$PREVIEW_APP/Contents/MacOS/TunaToolsPreview"
cat > "$PREVIEW_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.delon.tunatools.preview</string>
<key>CFBundleName</key><string>TunaTools Preview</string>
<key>CFBundleExecutable</key><string>TunaToolsPreview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
codesign --force --sign - --timestamp=none "$PREVIEW_APP"
xcrun swiftc "${TEST_FLAGS[@]}" -module-name TunaToolsWindowTests "${COMMON[@]}" "$ROOT/Tests/WindowTests.swift" \
  -o "$BUILD/window-tests"
"$ROOT/test-ports.sh"
"$ROOT/test-connection.sh"
"$ROOT/test-ports-fixture.sh"
printf 'Built and verified TunaToolsExtension in %s/Dist\n' "$ROOT"
