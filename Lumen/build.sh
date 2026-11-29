#!/bin/zsh
# Baut Lumen.app (Universal: arm64 + x86_64) und Lumen.dmg.  Aufruf: ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Lumen"
BUILD="build"
APP="$BUILD/$APP_NAME.app"
SDK="$(xcrun --show-sdk-path)"

echo "▸ Kompiliere …"
rm -rf "$APP" "$BUILD/dmg" "$BUILD/$APP_NAME.dmg"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/de.lproj"
for arch in arm64 x86_64; do
  xcrun swiftc -O -wmo -swift-version 5 -parse-as-library \
    -target "$arch-apple-macos26.0" -sdk "$SDK" \
    Sources/*.swift -o "$BUILD/$APP_NAME-$arch"
done
lipo -create "$BUILD/$APP_NAME-arm64" "$BUILD/$APP_NAME-x86_64" -output "$APP/Contents/MacOS/$APP_NAME"

echo "▸ Icon …"
if [[ ! -f "$BUILD/AppIcon.icns" || Scripts/make_icon.swift -nt "$BUILD/AppIcon.icns" ]]; then
  ICONSET="$BUILD/AppIcon.iconset"
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  xcrun swift Scripts/make_icon.swift "$BUILD/icon_1024.png"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$BUILD/AppIcon.icns"
fi
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -n "${LUMEN_VERSION:-}" ]]; then
  # z. B. LUMEN_VERSION=1.2.0 ./build.sh  (wird vom Release-Workflow aus dem Git-Tag gesetzt)
  plutil -replace CFBundleShortVersionString -string "$LUMEN_VERSION" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "${LUMEN_BUILD:-1}" "$APP/Contents/Info.plist"
fi
echo '"CFBundleName" = "Lumen";' > "$APP/Contents/Resources/de.lproj/InfoPlist.strings"

echo "▸ Signiere (ad hoc) …"
codesign --force --deep --sign - "$APP"

echo "▸ Erzeuge DMG …"
STAGE="$BUILD/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Programme"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$BUILD/$APP_NAME.dmg" >/dev/null
rm -rf "$STAGE"

echo "✓ Fertig: $BUILD/$APP_NAME.dmg"
