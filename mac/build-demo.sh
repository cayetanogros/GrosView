#!/bin/zsh
# Builds "build/GrosView Demo.app": the app plus the scripted, self-recording tour used for the
# presentation video (Sources/GrosView/Demo.swift, compiled only with -DDEMO).
# Its own bundle id, so the Screen Recording permission it needs never applies to the real app.
# Run: open "build/GrosView Demo.app" -> records to "/Users/Shared/GrosView Demo Output/".
set -euo pipefail
cd "$(dirname "$0")"

FLAGS=(-c release -Xswiftc -DDEMO --scratch-path .build-demo)
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/GrosView"
APP="build/GrosView Demo.app"
STAGE="$(mktemp -d)/GrosView Demo.app"

mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$BIN" "$STAGE/Contents/MacOS/GrosView"
cp Info.plist "$STAGE/Contents/Info.plist"
cp -R Resources/*.lproj "$STAGE/Contents/Resources/"
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleIdentifier com.grosview.GrosView.demo" \
  -c "Set :CFBundleName GrosView Demo" \
  -c "Set :CFBundleDisplayName GrosView Demo" \
  "$STAGE/Contents/Info.plist"
[ -f build/GrosView.app/Contents/Resources/AppIcon.icns ] || ./build-app.sh
cp build/GrosView.app/Contents/Resources/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"

IDENTITY="GrosView Local Signing"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  codesign --force --sign "$IDENTITY" "$STAGE"
else
  codesign --force --sign - "$STAGE"
fi

mkdir -p build
rm -rf "$APP"
mv "$STAGE" "$APP"
echo "Built $APP"
