#!/bin/zsh
# Builds the app and packs it into build/GrosView-<version>.dmg, with an Applications
# shortcut so installing is dragging the app onto it.
set -euo pipefail
cd "$(dirname "$0")"

./build-app.sh

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)"
DMG="build/GrosView-$VERSION.dmg"
STAGE="$(mktemp -d)/GrosView"

mkdir -p "$STAGE"
# ditto keeps the code signature and extended attributes intact.
ditto build/GrosView.app "$STAGE/GrosView.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "GrosView" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG" >/dev/null
rm -rf "$(dirname "$STAGE")"

echo "Built $DMG"
