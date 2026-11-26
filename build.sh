#!/bin/sh
# Builds Pip.app (works on Apple Silicon and Intel Macs) into ./app, where the plugin runs it from.
set -e
cd "$(dirname "$0")"
APP=app/Pip.app
TMP=$(mktemp -d)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" -o "$TMP/Pip-$ARCH" Sources/*.swift
done
lipo -create "$TMP/Pip-arm64" "$TMP/Pip-x86_64" -output "$APP/Contents/MacOS/Pip"
rm -rf "$TMP"
cp Resources/cat.png "$APP/Contents/Resources/cat.png"
VERSION=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' .claude-plugin/plugin.json)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Pip</string>
  <key>CFBundleDisplayName</key><string>Pip</string>
  <key>CFBundleIdentifier</key><string>local.pip.deskpet</string>
  <key>CFBundleExecutable</key><string>Pip</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION:-0.0}</string>
  <key>CFBundleVersion</key><string>${VERSION:-0.0}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Pip"))"
