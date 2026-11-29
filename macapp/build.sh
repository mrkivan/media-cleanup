#!/bin/bash
# Build "Media Cleanup.app" (universal: Apple Silicon + Intel).
#
#   macapp/build.sh            build into macapp/build/
#   macapp/build.sh --install  build and copy to /Applications
#   macapp/build.sh --release  build, zip into dist/, print sha256, write the Homebrew cask
#
# Signing: ad-hoc by default. Set SIGN_IDENTITY="Developer ID Application: …" to sign for
# distribution, then notarize the zip (see RELEASING.md).
set -euo pipefail
cd "$(dirname "$0")"
ROOT=..
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
BUNDLE_ID="io.github.mrkivan.mediacleanup"
BUILD=build
APP="$BUILD/Media Cleanup.app"
MODE="${1:-}"

rm -rf "$BUILD"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "• Compiling $VERSION (arm64 + x86_64)"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13.0" -o "$BUILD/MediaCleanup-$arch" main.swift -framework Cocoa -framework WebKit
done
lipo -create -output "$APP/Contents/MacOS/MediaCleanup" "$BUILD/MediaCleanup-arm64" "$BUILD/MediaCleanup-x86_64"
rm "$BUILD"/MediaCleanup-*

echo "• Icon"
swiftc -o "$BUILD/makeicon" makeicon.swift -framework Cocoa
"$BUILD/makeicon" "$BUILD/icon.png"
ICONSET="$BUILD/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$BUILD/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$BUILD/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET" "$BUILD/makeicon"

echo "• Resources"
cp "$ROOT/index.html" "$ROOT/server.py" "$ROOT/scan.py" "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Media Cleanup</string>
  <key>CFBundleDisplayName</key><string>Media Cleanup</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>MediaCleanup</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSRemovableVolumesUsageDescription</key><string>Media Cleanup reads your external drives to list photos and videos. It never changes them.</string>
</dict></plist>
PLIST

if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "• Signing with: $SIGN_IDENTITY (hardened runtime)"
  codesign --force --deep --options runtime --timestamp -s "$SIGN_IDENTITY" "$APP"
else
  echo "• Signing ad-hoc (not notarizable)"
  codesign --force --deep -s - "$APP" >/dev/null
fi
codesign --verify --deep --strict "$APP"

case "$MODE" in
  --install)
    DEST="/Applications/Media Cleanup.app"
    osascript -e 'tell application "Media Cleanup" to quit' >/dev/null 2>&1 || true
    rm -rf "$DEST"; cp -R "$APP" "$DEST"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true
    echo "Installed: $DEST"
    ;;
  --release)
    mkdir -p "$ROOT/dist"
    ZIP="$ROOT/dist/MediaCleanup-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
    SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
    sed -e "s/@VERSION@/$VERSION/g" -e "s/@SHA256@/$SHA/g" \
      "$ROOT/packaging/homebrew/media-cleanup.rb.in" > "$ROOT/packaging/homebrew/media-cleanup.rb"
    echo "Release zip: $ZIP"
    echo "sha256:      $SHA"
    echo "Cask:        packaging/homebrew/media-cleanup.rb"
    ;;
  *) echo "Built: macapp/$APP" ;;
esac
