#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tuist install
tuist generate --no-open
./scripts/fix-swiftterm-metal.sh
xcodebuild build -quiet -scheme ClaudeBar -workspace ClaudeBar.xcworkspace \
  -destination 'platform=macOS,arch=arm64' -configuration Release \
  -derivedDataPath .derivedData CODE_SIGN_IDENTITY="-" CODE_SIGNING_ALLOWED=YES

mkdir -p dist
stage=$(mktemp -d "$PWD/dist/build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/image"
app="$stage/image/AI用量.app"
ditto .derivedData/Build/Products/Release/ClaudeBar.app "$app"
plist="$app/Contents/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$plist")" = AI用量
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = com.one7.ai-usage
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
base="$stage/AI-Usage-macOS-arm64"
ditto -c -k --sequesterRsrc --keepParent "$app" "$base.zip"
unzip -tq "$base.zip"
ln -s /Applications "$stage/image/Applications"
hdiutil create -volname AI用量 -srcfolder "$stage/image" -format UDZO "$base.dmg"
hdiutil verify "$base.dmg"
mv "$base.zip" "$base.dmg" dist/
