#!/bin/zsh
# Builds PushScan.app and packages it as PushScan-<version>.dmg next to this script:
# the app, a shortcut to Applications to drag it onto, and a short read-me.
set -euo pipefail
cd "${0:A:h}"
./build.sh
APP=~/Library/Caches/PushScan-build/PushScan.app
VERSION=$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)
DMG="PushScan-$VERSION.dmg"

STAGE=$(mktemp -d)/PushScan
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/PushScan.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read Me.txt" <<'EOF'
PushScan — scan from your Brother printer's Scan button to this Mac

INSTALL
1. Drag PushScan onto the Applications folder.
2. Open PushScan from Applications.
   macOS will say it can't check PushScan for malware, because it isn't from the App Store
   or an identified developer. Click Done, then open System Settings → Privacy & Security,
   scroll down and click "Open Anyway" next to PushScan, and confirm. You only do this once.
3. Allow PushScan to find devices on your local network when asked.
4. PushScan's Settings open on first launch. It finds your Brother printer by itself; if you
   have more than one, choose it with Find Printers on the Printer tab. It starts automatically
   when you log in.

SCAN
On the printer: Scan → Scan to PC → pick this Mac's name → File, OCR, Image or Email.
Or click PushScan's icon in the menu bar → Scan Document or Scan Photo.

Each Mac shows up on the printer under its own name.
EOF

# Volume icon from the app icon.
cp "$APP/Contents/Resources/PushScan.icns" "$STAGE/.VolumeIcon.icns"

rm -f "$DMG"
TMP_DMG=$(mktemp -d)/rw.dmg
hdiutil create -quiet -volname "PushScan" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$TMP_DMG"
MOUNT=$(mktemp -d)/mnt && mkdir -p "$MOUNT"
hdiutil attach -quiet -nobrowse -noverify -noautoopen -mountpoint "$MOUNT" "$TMP_DMG"
# Tell Finder the volume has a custom icon.
SetFile -a C "$MOUNT" 2>/dev/null || xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$MOUNT"
hdiutil detach -quiet "$MOUNT"
OUT=$(mktemp -d)/$DMG
hdiutil convert -quiet "$TMP_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUT"
codesign --force --sign - "$OUT"
ditto --noextattr "$OUT" "$DMG"
echo "Made $PWD/$DMG"
