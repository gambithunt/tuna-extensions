#!/bin/bash
# Maintainers: builds the signed, notarized download. Publishes nothing.
#   NOTARY_PROFILE=<saved notarytool profile> GlassSkin/release.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a profile saved with xcrun notarytool store-credentials}"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
WORK="$ROOT/../.build/GlassSkinRelease"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$ROOT/Info.plist")"
APP="$WORK/image/Install Liquid Glass Skin.app"
DMG="$ROOT/Dist/Liquid-Glass-Skin-$VERSION.dmg"
sign() { codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"; }

GLASSSKIN_ARCHS="arm64 x86_64" "$ROOT/build.sh"
rm -rf "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
ditto "$ROOT/Dist/GlassSkin.framework" "$APP/Contents/Frameworks/GlassSkin.framework"
SLICES=()
for ARCH in arm64 x86_64; do
  xcrun swiftc -parse-as-library -swift-version 5 -O -target "$ARCH-apple-macosx26.0" "$ROOT/Installer/InstallerApp.swift" -o "$WORK/installer-$ARCH"
  SLICES+=("$WORK/installer-$ARCH")
done
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/Installer"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.delon.tuna.glass-installer</string>
<key>CFBundleName</key><string>Install Liquid Glass Skin</string>
<key>CFBundleExecutable</key><string>Installer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
sign "$APP/Contents/Frameworks/GlassSkin.framework"
sign "$APP"
codesign --verify --deep --strict "$APP"

notarize() { xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 30m | tee "$WORK/notary.log"; grep -q 'status: Accepted' "$WORK/notary.log"; }
# The app gets its own ticket, so it still opens offline once copied out of the image.
ditto -c -k --keepParent "$APP" "$WORK/app.zip"
notarize "$WORK/app.zip"
xcrun stapler staple "$APP"
rm -f "$DMG"
hdiutil create -quiet -volname "Liquid Glass Skin" -srcfolder "$WORK/image" -format UDZO "$DMG"
sign "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
printf 'Ready: %s\n' "$DMG"
shasum -a 256 "$DMG"
