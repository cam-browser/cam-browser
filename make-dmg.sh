#!/bin/bash
# Builds Cam and packs build/Cam.app into an unsigned, non-notarized disk image:
#   build/Cam-<version>.dmg and build/Cam.dmg (drag Cam into Applications), plus .sha256 files
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${CAM_VERSION:-$(sed -n 's/^VERSION="${CAM_VERSION:-\(.*\)}"$/\1/p' build.sh)}"
CAM_VERSION="$VERSION" ./build.sh
WORK=$(mktemp -d); STAGE="$WORK/stage"; mkdir "$STAGE"
trap 'rm -rf "$WORK"' EXIT
cp -R build/Cam.app "$STAGE/Cam.app"
ln -s /Applications "$STAGE/Applications"
DMG="build/Cam-$VERSION.dmg"
rm -f "$DMG"
mkdir "$STAGE/.background"
cp icon/dmg-background.tiff "$STAGE/.background/background.tiff"

# Finder keeps a window's look in the disk image itself, so lay it out on a writable copy first.
# Every release must have it: if Finder can't lay it out, or the finished image doesn't carry it, this stops.
# (A fork or a machine without Finder: CAM_PLAIN_DMG=1 makes a plain image.) The grey window that shows for a
# moment while this runs is the working copy before its picture is set.
RW="$WORK/rw.dmg"; VOL="Cam $VERSION"
[ ! -e "/Volumes/$VOL" ] || { echo "Eject \"$VOL\" first."; exit 1; }
hdiutil create -volname "$VOL" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
hdiutil attach "$RW" -readwrite -noautoopen -quiet
osascript - "$VOL" <<'APPLESCRIPT' >/dev/null || [ "${CAM_PLAIN_DMG:-}" = 1 ] || { echo "Finder couldn't lay out the sunrise window; no release image made." >&2; hdiutil detach "/Volumes/$VOL" -quiet || true; exit 1; }
on run argv
  tell application "Finder"
    tell disk (item 1 of argv)
      open
      set w to container window
      set current view of w to icon view
      set toolbar visible of w to false
      set statusbar visible of w to false
      set pathbar visible of w to false
      set bounds of w to {240, 140, 900, 592}
      set o to icon view options of w
      set arrangement of o to not arranged
      set icon size of o to 112
      set text size of o to 13
      set background picture of o to file ".background:background.tiff"
      set position of item "Cam.app" to {170, 178}
      set position of item "Applications" to {490, 178}
      set extension hidden of item "Cam.app" to true
      update without registering applications
      delay 2
      close
    end tell
  end tell
end run
APPLESCRIPT
sync
for _ in 1 2 3 4 5; do hdiutil detach "/Volumes/$VOL" -quiet && break; sleep 1; done
[ ! -e "/Volumes/$VOL" ] || { echo "Couldn't eject the working image."; exit 1; }
hdiutil convert "$RW" -format UDZO -ov -o "$DMG" >/dev/null
# Look inside the finished image: the picture, its place in the window settings, and both icons.
if [ "${CAM_PLAIN_DMG:-}" != 1 ]; then
  CHECK="$WORK/check"; mkdir "$CHECK"
  hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$CHECK" -quiet
  OK=1
  cmp -s "$CHECK/.background/background.tiff" icon/dmg-background.tiff || OK=0
  grep -qa backgroundImageAlias "$CHECK/.DS_Store" 2>/dev/null || OK=0
  [ -d "$CHECK/Cam.app" ] && [ -L "$CHECK/Applications" ] || OK=0
  hdiutil detach "$CHECK" -quiet
  [ "$OK" = 1 ] || { rm -f "$DMG"; echo "The finished image lost its sunrise window; no release image made." >&2; exit 1; }
  echo "Sunrise window: ok"
fi
# Release assets: a versioned DMG plus a stable "Cam.dmg" (what install.sh and the
# releases/latest/download/Cam.dmg link fetch), each with a SHA-256 checksum file.
cp "$DMG" build/Cam.dmg
( cd build && shasum -a 256 "Cam-$VERSION.dmg" > "Cam-$VERSION.dmg.sha256" && shasum -a 256 Cam.dmg > Cam.dmg.sha256 )
cat build/Cam.dmg.sha256
echo "Release assets in $(pwd)/build: Cam-$VERSION.dmg, Cam.dmg and their .sha256 files"
