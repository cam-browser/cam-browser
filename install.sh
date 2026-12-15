#!/bin/bash
# Installs (or updates) Cam, the Liquid Glass browser for macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/cam-browser/cam-browser/main/install.sh | bash
#
# What it does, step by step:
#   1. Downloads the latest Cam.dmg and its SHA-256 checksum from GitHub Releases.
#   2. Verifies the checksum (stops if it doesn't match).
#   3. Quits Cam if it's running (your tabs come back on the next launch).
#   4. Copies Cam.app into /Applications (or ~/Applications if /Applications isn't writable).
#   5. Opens Cam.
# It never asks for your password and never touches any other app.
set -euo pipefail

# Everything is in main(), called on the last line: a download cut off halfway runs nothing.
main() {
REPO="${CAM_REPO:-cam-browser/cam-browser}"
BASE="${CAM_INSTALL_BASE:-https://github.com/$REPO/releases/latest/download}"
BUNDLE_ID="app.cam.browser"

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

# Requirements: macOS 26+ on Apple silicon.
[ "$(uname -s)" = "Darwin" ] || fail "Cam runs on macOS only."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 26 ] || fail "Cam needs macOS 26 or later (you have $(sw_vers -productVersion))."
[ "$(uname -m)" = "arm64" ] || fail "Cam's release builds are for Apple silicon. On an Intel Mac, build it from source."

# Where to install.
if [ -n "${CAM_INSTALL_DIR:-}" ]; then DEST="$CAM_INSTALL_DIR"
elif [ -w /Applications ]; then DEST="/Applications"
else DEST="$HOME/Applications"; mkdir -p "$DEST"; fi
TARGET="$DEST/Cam.app"

# Never replace a different app that happens to be called Cam.app.
if [ -d "$TARGET" ]; then
  existing=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$TARGET/Contents/Info.plist" 2>/dev/null || true)
  [ "$existing" = "$BUNDLE_ID" ] || fail "$TARGET belongs to another app ($existing). Move it away and run this again."
  old=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$TARGET/Contents/Info.plist" 2>/dev/null || echo "?")
  say "Updating Cam $old in $DEST"
else
  say "Installing Cam into $DEST"
fi

TMP=$(mktemp -d)
MNT="$TMP/mnt"
cleanup() { hdiutil detach "$MNT" -quiet 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

say "Downloading the latest release"
# https only, also after redirects (a custom base, used for testing, may be local http).
PROTO=(--proto '=https'); [ -z "${CAM_INSTALL_BASE:-}" ] || PROTO=(--proto '=https,http')
curl "${PROTO[@]}" -fL --progress-bar "$BASE/Cam.dmg" -o "$TMP/Cam.dmg" || fail "Download failed. Check your connection or https://github.com/$REPO/releases"
curl "${PROTO[@]}" -fsSL "$BASE/Cam.dmg.sha256" -o "$TMP/Cam.dmg.sha256" || fail "Couldn't download the checksum."

say "Verifying the download"
expected=$(awk '{print $1}' "$TMP/Cam.dmg.sha256")
actual=$(shasum -a 256 "$TMP/Cam.dmg" | awk '{print $1}')
[ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "Checksum mismatch: the download is damaged or was changed. Nothing was installed."

mkdir -p "$MNT"
hdiutil attach "$TMP/Cam.dmg" -nobrowse -readonly -mountpoint "$MNT" -quiet || fail "Couldn't open the disk image."
[ -d "$MNT/Cam.app" ] || fail "Cam.app isn't in the disk image."
new=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$MNT/Cam.app/Contents/Info.plist")
id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$MNT/Cam.app/Contents/Info.plist")
[ "$id" = "$BUNDLE_ID" ] || fail "Unexpected app in the disk image ($id)."

# Quit the running Cam (identified by its bundle id, so no other app is touched).
if [ -z "${CAM_INSTALL_DIR:-}" ] && osascript -e "application id \"$BUNDLE_ID\" is running" 2>/dev/null | grep -q true; then
  say "Quitting Cam (your tabs come back when it reopens)"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do
    osascript -e "application id \"$BUNDLE_ID\" is running" 2>/dev/null | grep -q true || break
    sleep 0.5
  done
fi

say "Copying Cam $new"
rm -rf "$TMP/Cam.app.new"
ditto "$MNT/Cam.app" "$TMP/Cam.app.new"
rm -rf "$TARGET"
mv "$TMP/Cam.app.new" "$TARGET"

say "Cam $new is ready in $DEST"
if [ -z "${CAM_INSTALL_DIR:-}" ] && [ -z "${CAM_NO_OPEN:-}" ]; then open "$TARGET"; fi
}

main "$@"
