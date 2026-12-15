#!/bin/bash
# Builds Cam and packs build/Cam.app into an unsigned, non-notarized disk image:
#   build/Cam-<version>.dmg and build/Cam.dmg (drag Cam into Applications), plus .sha256 files
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${CAM_VERSION:-0.1.1}"
CAM_VERSION="$VERSION" ./build.sh
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R build/Cam.app "$STAGE/Cam.app"
ln -s /Applications "$STAGE/Applications"
DMG="build/Cam-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "Cam $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
# Release assets: a versioned DMG plus a stable "Cam.dmg" (what install.sh and the
# releases/latest/download/Cam.dmg link fetch), each with a SHA-256 checksum file.
cp "$DMG" build/Cam.dmg
( cd build && shasum -a 256 "Cam-$VERSION.dmg" > "Cam-$VERSION.dmg.sha256" && shasum -a 256 Cam.dmg > Cam.dmg.sha256 )
cat build/Cam.dmg.sha256
echo "Release assets in $(pwd)/build: Cam-$VERSION.dmg, Cam.dmg and their .sha256 files"
