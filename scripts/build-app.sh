#!/bin/bash
# Builds dist/Music Library Live.app and dist/Music Library Live.zip
# (Apple silicon + Intel, macOS 11 or later) with page/index.html bundled.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh

PAGE_VERSION=$(tr -d '[:space:]' < page/VERSION)
SHELL_VERSION=$(tr -d '[:space:]' < app/SHELL_VERSION)
[ -s app/public-key.txt ] || die "No app/public-key.txt. Run scripts/setup-signing.sh first."
PUBKEY=$(tr -d '[:space:]' < app/public-key.txt)

APP="dist/Music Library Live.app"
rm -rf "$APP" build/app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/app dist

sed -e "s|__PUBLIC_KEY__|$PUBKEY|" -e "s|__SHELL_VERSION__|$SHELL_VERSION|" app/main.swift > build/app/main.swift
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -sdk "$SDK" -target "$arch-apple-macos11" build/app/main.swift -o "build/app/$arch"
done
lipo -create build/app/arm64 build/app/x86_64 -output "$APP/Contents/MacOS/MusicLibraryLive"

cp app/Info.plist "$APP/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
$PB -c "Set :CFBundleShortVersionString $SHELL_VERSION.$PAGE_VERSION" -c "Set :CFBundleVersion $SHELL_VERSION" "$APP/Contents/Info.plist"
$PB -c "Add :MLLPageVersion string $PAGE_VERSION" -c "Add :MLLShellVersion string $SHELL_VERSION" "$APP/Contents/Info.plist"
strip_page page/index.html > "$APP/Contents/Resources/index.html"

ICON=build/app/AppIcon.iconset; mkdir -p "$ICON"
for s in 16 32 128 256 512; do
  sips -z $s $s app/icon_1024.png --out "$ICON/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) app/icon_1024.png --out "$ICON/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICON" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP"
rm -f "dist/Music Library Live.zip"
(cd dist && ditto -c -k --sequesterRsrc --keepParent "Music Library Live.app" "Music Library Live.zip")
echo "Built app shell $SHELL_VERSION with page version $PAGE_VERSION: $PWD/dist/Music Library Live.zip"
