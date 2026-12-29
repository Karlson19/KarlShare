#!/bin/bash
# Packs the macOS build into dist/karlshare-macos.dmg.
# With an APK as the first argument, KarlShare can give itself to Android phones.
set -euo pipefail
cd "$(dirname "$0")/../.."
disk=$(mktemp -d); app="$disk/KarlShare.app"
ditto build/macos/Build/Products/Release/karlshare.app "$app"
[ -n "${1:-}" ] && cp "$1" "$app/Contents/Resources/KarlShare.apk"
# Signed by nobody in particular: without a signature, a Mac with an Apple chip
# does not open it at all. Again, because the APK came in after the first time.
codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$disk/Applications"
mkdir -p dist
hdiutil create -volname KarlShare -srcfolder "$disk" -format UDZO -ov dist/karlshare-macos.dmg
lipo -archs "$app/Contents/MacOS/karlshare"
ls -la dist
