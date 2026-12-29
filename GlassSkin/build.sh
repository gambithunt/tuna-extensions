#!/bin/bash
# Builds GlassSkin.framework (a Tuna theme) and checks that it loads.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/../.build/GlassSkin"
SDK="$ROOT/../sdk/TunaKit.xcframework/macos-arm64_x86_64"
FRAMEWORK="$ROOT/Dist/GlassSkin.framework"
[[ -d "$SDK/TunaKit.framework/Modules" ]] || "$ROOT/../scripts/fetch-tunakit.sh"
mkdir -p "$BUILD" "$FRAMEWORK/Versions/A/Resources"
ARCHS="${GLASSSKIN_ARCHS:-$(uname -m)}"
SHARED=(-swift-version 5 -module-cache-path "$BUILD/module-cache" -F "$SDK" -framework TunaKit)
FLAGS=(-target "$(uname -m)-apple-macosx26.0" "${SHARED[@]}")
SLICES=()
for ARCH in $ARCHS; do
  xcrun swiftc -target "$ARCH-apple-macosx26.0" "${SHARED[@]}" -O -emit-library -module-name GlassSkin \
    -Xlinker -install_name -Xlinker '@rpath/GlassSkin.framework/Versions/A/GlassSkin' \
    "$ROOT"/Sources/*.swift -o "$BUILD/GlassSkin-$ARCH"
  SLICES+=("$BUILD/GlassSkin-$ARCH")
done
lipo -create "${SLICES[@]}" -output "$FRAMEWORK/Versions/A/GlassSkin"
cp "$ROOT/Info.plist" "$FRAMEWORK/Versions/A/Resources/Info.plist"
ln -sfn A "$FRAMEWORK/Versions/Current"
ln -sfn Versions/Current/GlassSkin "$FRAMEWORK/GlassSkin"
ln -sfn Versions/Current/Resources "$FRAMEWORK/Resources"
codesign --force --sign - --timestamp=none "$FRAMEWORK"
RUNTIME=/Applications/Tuna.app/Contents/Frameworks
[[ -d "$RUNTIME/TunaKit.framework" ]] || RUNTIME="$SDK"
xcrun swiftc "${FLAGS[@]}" -parse-as-library -Xlinker -rpath -Xlinker "$RUNTIME" "$ROOT/Tests/FakeModel.swift" "$ROOT/Tests/LoadTest.swift" -o "$BUILD/load-test" &
LOAD=$!
xcrun swiftc "${FLAGS[@]}" -parse-as-library -Xlinker -rpath -Xlinker "$RUNTIME" "$ROOT/Tests/FakeModel.swift" "$ROOT/Tests/Preview.swift" -o "$BUILD/preview"
wait "$LOAD"
"$BUILD/load-test" "$FRAMEWORK"
