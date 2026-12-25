#!/bin/bash
# Builds Cam and packs build/Cam.app into a disk image:
#   build/Cam-<version>.dmg and build/Cam.dmg (drag Cam into Applications), plus .sha256 files
#
# By default nothing is signed with a certificate or sent to Apple (a fork needs no Apple account).
# For a release that opens without a Gatekeeper warning, set both:
#   CAM_SIGN_IDENTITY="Developer ID Application: Jane Doe (ABCDE12345)"
#   CAM_NOTARY_PROFILE=<a profile saved with `xcrun notarytool store-credentials`>
# Then the app is notarized and stapled before it goes into the image, and the image itself is
# signed, notarized and stapled. If Apple turns either down, no release image is left behind.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${CAM_VERSION:-$(sed -n 's/^VERSION="${CAM_VERSION:-\(.*\)}"$/\1/p' build.sh)}"
CAM_VERSION="$VERSION" ./build.sh
WORK=$(mktemp -d); STAGE="$WORK/stage"; mkdir "$STAGE"
trap 'rm -rf "$WORK"' EXIT
NOTARIZE=0
if [ -n "${CAM_NOTARY_PROFILE:-}" ]; then
  [ -n "${CAM_SIGN_IDENTITY:-}" ] || { echo "CAM_NOTARY_PROFILE needs CAM_SIGN_IDENTITY (a Developer ID Application certificate)." >&2; exit 1; }
  NOTARIZE=1
fi
notarize() {  # $1: a zip or disk image. Waits for Apple's answer; anything but "Accepted" stops the script.
  xcrun notarytool submit "$1" --keychain-profile "$CAM_NOTARY_PROFILE" --wait --timeout 30m 2>&1 | tee "$WORK/notary.log" | grep -E "^ *(id|status):" || true
  grep -q "status: Accepted" "$WORK/notary.log" || { echo "Apple did not accept $(basename "$1"). Details: xcrun notarytool log <id> --keychain-profile $CAM_NOTARY_PROFILE" >&2; return 1; }
}
if [ "$NOTARIZE" = 1 ]; then
  # The app gets its own ticket first, so the copy people drag out of the image opens offline too.
  ditto -c -k --keepParent build/Cam.app "$WORK/Cam.zip"
  notarize "$WORK/Cam.zip"
  xcrun stapler staple -q build/Cam.app
fi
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
if [ -n "${CAM_SIGN_IDENTITY:-}" ]; then codesign --force --timestamp -s "$CAM_SIGN_IDENTITY" "$DMG"; fi
if [ "$NOTARIZE" = 1 ]; then
  notarize "$DMG" || { rm -f "$DMG"; exit 1; }
  xcrun stapler staple -q "$DMG"
  spctl -a -t open --context context:primary-signature "$DMG" || { rm -f "$DMG"; echo "Gatekeeper does not accept the finished image." >&2; exit 1; }
  echo "Notarized and stapled: ok"
fi
# Release assets: a versioned DMG plus a stable "Cam.dmg" (what install.sh and the
# releases/latest/download/Cam.dmg link fetch), each with a SHA-256 checksum file.
cp "$DMG" build/Cam.dmg
( cd build && shasum -a 256 "Cam-$VERSION.dmg" > "Cam-$VERSION.dmg.sha256" && shasum -a 256 Cam.dmg > Cam.dmg.sha256 )
cat build/Cam.dmg.sha256
echo "Release assets in $(pwd)/build: Cam-$VERSION.dmg, Cam.dmg and their .sha256 files"
