#!/bin/bash
# Builds and signs PadDeck.app next to Package.swift.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product PadDeck
bin="$(swift build -c release --show-bin-path)/PadDeck"
app="PadDeck.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/PadDeck"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.paddeck</string>
  <key>CFBundleName</key><string>PadDeck</string>
  <key>CFBundleExecutable</key><string>PadDeck</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>ko</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>설정 파일에 적은 명령이 다른 앱을 제어할 때 필요합니다.</string>
</dict>
</plist>
PLIST

# A stable identity keeps the Accessibility grant across rebuilds. "-" is ad-hoc.
identity="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
if [ -z "$identity" ]; then
  echo "Apple Development 인증서가 없어 ad-hoc으로 서명합니다. 다시 빌드하면 권한을 다시 줘야 할 수 있습니다." >&2
  identity="-"
fi
xattr -cr "$app"
codesign --force --timestamp=none --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"
echo "완료: $PWD/$app"
