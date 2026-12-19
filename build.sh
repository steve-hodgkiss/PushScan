#!/bin/zsh
# Builds PushScan.app (Apple silicon) in ~/Library/Caches/PushScan-build.
# It's built outside this folder because iCloud Drive adds file attributes that break code signing.
set -euo pipefail
cd "${0:A:h}"
BUILD=~/Library/Caches/PushScan-build
mkdir -p "$BUILD"
APP="$BUILD/PushScan.app"
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS"
SOURCES=(main.swift Printer.swift Scanning.swift Discovery.swift AutoSize.swift Folders.swift App.swift)
swiftc -O -target arm64-apple-macos13 $SOURCES -o "$APP/Contents/MacOS/PushScan"
# Icon: render once, then build the .icns from it.
[ -f icon-1024.png ] || swift make-icon.swift icon-1024.png
ICONSET=$(mktemp -d)/PushScan.iconset && mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
mkdir -p "$APP/Contents/Resources" && iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/PushScan.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.pushscan.agent</string>
  <key>CFBundleName</key><string>PushScan</string>
  <key>CFBundleExecutable</key><string>PushScan</string>
  <key>CFBundleIconFile</key><string>PushScan</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.8.2</string>
  <key>CFBundleVersion</key><string>15</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 Steve Hodgkiss. MIT licence.</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>LSRequiresNativeExecution</key><true/>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSBonjourServices</key><array>
    <string>_scanner._tcp</string><string>_uscan._tcp</string><string>_ipp._tcp</string><string>_pdl-datastream._tcp</string>
  </array>
  <key>NSLocalNetworkUsageDescription</key><string>PushScan finds your Brother printer and talks to it so its Scan button can send scans to this Mac.</string>
</dict>
</plist>
PLIST
# The licences have to travel with the app.
cp LICENSE THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/"
# The first time the sandboxed app runs, macOS moves its settings and log into its container.
cat > "$APP/Contents/Resources/container-migration.plist" <<'MIGRATE'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Move</key>
  <array>
    <string>${Library}/Preferences/local.pushscan.agent.plist</string>
    <string>${Library}/Logs/PushScan.log</string>
    <string>${Library}/Logs/PushScan.old.log</string>
  </array>
</dict>
</plist>
MIGRATE
# Hardened Runtime (--options runtime) and the App Sandbox (PushScan.entitlements).
codesign --force --sign - --options runtime --entitlements PushScan.entitlements "$APP"
echo "Built $APP"
