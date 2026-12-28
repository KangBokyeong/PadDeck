#!/bin/bash
# Builds dist/PadDeck-<version>.zip for download: Apple silicon and Intel, ad-hoc signed.
# Ad-hoc on purpose: a development certificate would publish the developer's name inside the app.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p dist
swift build -c release --product PadDeck --arch x86_64 --scratch-path .build/intel > dist/intel.log 2>&1 &
intel=$!
./scripts/build.sh
wait "$intel" || { cat dist/intel.log >&2; exit 1; }

version="$(plutil -extract CFBundleShortVersionString raw PadDeck.app/Contents/Info.plist)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
app="$stage/PadDeck.app"
ditto PadDeck.app "$app"
rm -rf "$app/Contents/_CodeSignature"
lipo -create "$(swift build -c release --show-bin-path)/PadDeck" \
  "$(swift build -c release --arch x86_64 --scratch-path .build/intel --show-bin-path)/PadDeck" \
  -output "$app/Contents/MacOS/PadDeck"
strip -S -x "$app/Contents/MacOS/PadDeck"
xattr -cr "$app"
codesign --force --timestamp=none --sign - "$app"
codesign --verify --strict "$app"

zip="PadDeck-$version.zip"
rm -f "dist/$zip" "dist/$zip.sha256"
ditto -c -k --norsrc --keepParent "$app" "dist/$zip"
(cd dist && shasum -a 256 "$zip" | tee "$zip.sha256")
