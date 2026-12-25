#!/bin/zsh
# Builds build/GrosView.app (release, signed) with Command Line Tools only.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/GrosView"
APP=build/GrosView.app
# Assembled aside and moved into place when complete: if Finder sees a half-built bundle
# (no icon yet), it caches the generic app icon for it.
STAGE="$(mktemp -d)/GrosView.app"

mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$BIN" "$STAGE/Contents/MacOS/GrosView"
cp Info.plist "$STAGE/Contents/Info.plist"
cp -R Resources/*.lproj "$STAGE/Contents/Resources/"

# App icon from ../logo.jpeg (square, shared with the Windows app), clipped to the macOS icon shape (see Scripts/make-icon.swift).
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
swift Scripts/make-icon.swift ../logo.jpeg "$ICONSET/master.png"
for size in 16 32 128 256 512; do
  sips -z $size $size "$ICONSET/master.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$ICONSET/master.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
rm "$ICONSET/master.png"
iconutil -c icns "$ICONSET" -o "$STAGE/Contents/Resources/AppIcon.icns"

# A stable certificate keeps macOS privacy permissions across rebuilds (see setup-signing.sh).
IDENTITY="GrosView Local Signing"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  codesign --force --sign "$IDENTITY" "$STAGE"
else
  echo "warning: \"$IDENTITY\" not found, signing ad-hoc. macOS will ask for permissions again after every build. Run ./setup-signing.sh once to fix it."
  codesign --force --sign - "$STAGE"
fi

mkdir -p build
rm -rf "$APP"
mv "$STAGE" "$APP"
# Tell Finder and Launch Services the bundle changed, so they reload its icon.
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"

echo "Built $APP"
