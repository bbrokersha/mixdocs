#!/bin/bash
# Builds a Release Mixdocs.app and packages it into a drag-to-Applications disk image.
#
#   scripts/build-dmg.sh              -> dist/Mixdocs-<version>.dmg
#   scripts/build-dmg.sh --install    -> also installs into /Applications and launches it
#
# Build products live in a temporary folder outside the repo, because folders synced by
# iCloud Drive add extended attributes that make codesign fail.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mixdocs-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

echo "==> Building Release"
xcodebuild -project Mixdocs.xcodeproj -scheme Mixdocs -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath "$WORK/DerivedData" build -quiet

APP="$WORK/DerivedData/Build/Products/Release/Mixdocs.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
codesign --verify --deep --strict "$APP"

echo "==> Creating disk image"
STAGE="$WORK/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Mixdocs.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$ROOT/dist"
DMG="$ROOT/dist/Mixdocs-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "Mixdocs $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" -quiet
echo "    $DMG"

if [[ "${1:-}" == "--install" ]]; then
    echo "==> Installing into /Applications"
    osascript -e 'quit app id "io.github.bbrokersha.Mixdocs"' >/dev/null 2>&1 || true
    pkill -x Mixdocs >/dev/null 2>&1 || true
    sleep 1
    rm -rf /Applications/Mixdocs.app
    ditto "$APP" /Applications/Mixdocs.app
    open /Applications/Mixdocs.app
    echo "    /Applications/Mixdocs.app"
fi
