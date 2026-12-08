#!/bin/sh
# Builds build/Touchbar Claude.app
set -e
cd "$(dirname "$0")"
APP="build/Touchbar Claude.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/* "$APP/Contents/Resources/"   # Pixelify Sans (SIL OFL 1.1) for the menu bar bubbles
swiftc -O -o "$APP/Contents/MacOS/TouchbarClaude" Sources/*.swift -framework Cocoa
# App icon, drawn from the mascot itself (idea from sabuz796's fork)
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
"$APP/Contents/MacOS/TouchbarClaude" --write-icon build/icon-1024.png
for sz in 16 32 128 256 512; do
  sips -z $sz $sz build/icon-1024.png --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
  sips -z $((sz*2)) $((sz*2)) build/icon-1024.png --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Touchbar Claude</string>
  <key>CFBundleDisplayName</key><string>Touchbar Claude</string>
  <key>CFBundleIdentifier</key><string>com.touchbarclaude.app</string>
  <key>CFBundleExecutable</key><string>TouchbarClaude</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>To bring your Claude session's tab forward when you tap the mascot, to type /model and /effort into it when you pick them on the Touch Bar, and to start Claude in Terminal.</string>
  <key>LSMinimumSystemVersion</key><string>10.15</string>
</dict></plist>
PLIST
# Sign with a real identity when there is one (TOUCHBAR_SIGN_ID, else the first "Apple Development"
# certificate, else the local "Touchbar Claude Local" one from make-signing-cert.sh), so macOS keeps the
# Accessibility permission across rebuilds. Ad-hoc signing changes identity every build.
SIGN_ID="${TOUCHBAR_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)}"
if [ -z "$SIGN_ID" ] && security find-certificate -c "Touchbar Claude Local" >/dev/null 2>&1; then
  SIGN_ID="Touchbar Claude Local"
fi
if [ -n "$SIGN_ID" ] && codesign --force --sign "$SIGN_ID" "$APP" >/dev/null 2>&1; then
  echo "Signed with $SIGN_ID"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "Built $APP"
