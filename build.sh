#!/bin/bash
# Builds build/Cam.app from source. It does NOT install anything: drag build/Cam.app
# into /Applications (or ~/Applications) yourself, or run ./make-dmg.sh for a disk image.
#
# Signing: ad-hoc by default. To sign with your own certificate (keeps Keychain
# "Always Allow" answers stable across rebuilds), set CAM_SIGN_IDENTITY, e.g.
#   CAM_SIGN_IDENTITY="Apple Development: Jane Doe (ABCDE12345)" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${CAM_VERSION:-0.2.5}"
BUILD_NUMBER="${CAM_BUILD:-1}"

swift build -c release
APP=build/Cam.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Cam "$APP/Contents/MacOS/Cam"
cp .build/release/cam-mcp "$APP/Contents/MacOS/cam-mcp"   # MCP server for AI agents
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Cam</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string></array>
  <key>CFBundleDisplayName</key><string>Cam</string>
  <key>CFBundleIdentifier</key><string>app.cam.browser</string>
  <key>CFBundleExecutable</key><string>Cam</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSFileQuarantineEnabled</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleURLTypes</key><array>
    <dict><key>CFBundleURLName</key><string>Web site URL</string>
      <key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array></dict>
    <dict><key>CFBundleURLName</key><string>Cam link</string>
      <key>CFBundleURLSchemes</key><array><string>cam</string></array></dict>
  </array>
  <key>CFBundleDocumentTypes</key><array>
    <dict><key>CFBundleTypeName</key><string>HTML document</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSItemContentTypes</key><array><string>public.html</string><string>public.xhtml</string><string>public.url</string></array></dict>
  </array>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppleEventsUsageDescription</key><string>To save Magnet notes to the Notes app.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>To save the files you download.</string>
  <key>NSLocalNetworkUsageDescription</key><string>A website you opened asked for this, often just by using video-call features. Cam itself never looks for devices on your network, and most sites work without it.</string>
  <key>NSCameraUsageDescription</key><string>Websites you allow (for example video calls) can use the camera.</string>
  <key>NSMicrophoneUsageDescription</key><string>Websites you allow can use the microphone for audio and video calls.</string>
  <key>NSAppTransportSecurity</key><dict>
    <key>NSAllowsArbitraryLoadsInWebContent</key><true/>
    <key>NSAllowsLocalNetworking</key><true/>
  </dict>
</dict></plist>
PLIST
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/en.lproj Resources/Fonts "$APP/Contents/Resources/"

# Hardened runtime with only the entitlements in Cam.entitlements (ready for notarization).
strip -S -x "$APP/Contents/MacOS/Cam" "$APP/Contents/MacOS/cam-mcp"
if [ -n "${CAM_SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp -s "$CAM_SIGN_IDENTITY" "$APP/Contents/MacOS/cam-mcp"
  codesign --force --options runtime --timestamp --entitlements Cam.entitlements -s "$CAM_SIGN_IDENTITY" "$APP"
else
  codesign --force --options runtime -s - "$APP/Contents/MacOS/cam-mcp"
  codesign --force --options runtime --entitlements Cam.entitlements -s - "$APP"
fi
echo "Built: $(pwd)/$APP"
