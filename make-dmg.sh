#!/bin/zsh
# Builds PushScan.app and packages it as PushScan-<version>.dmg next to this script:
# the app and a shortcut to Applications, over a background showing where to drag it.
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
# The window's background: a paper airplane flying from the app to Applications, drawn at 1x and 2x
# and joined into one TIFF so it's sharp on Retina screens.
mkdir -p "$STAGE/.background"
BG=$(mktemp -d)
swift make-dmg-background.swift "$BG/1x.png" 1
swift make-dmg-background.swift "$BG/2x.png" 2
tiffutil -cathidpicheck "$BG/1x.png" "$BG/2x.png" -out "$STAGE/.background/background.tiff" 2>/dev/null

rm -f "$DMG"
TMP_DMG=$(mktemp -d)/rw.dmg
hdiutil create -quiet -volname "PushScan" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$TMP_DMG"
# Finder has to see the disk to lay out its window, so this mount isn't hidden.
if [ -d /Volumes/PushScan ]; then
  echo "Eject the PushScan disk that's already open, then run this again." >&2
  exit 1
fi
# (hdiutil warns that attach is deprecated in favour of diskutil, but it still works on every macOS.)
DEVICE=$(hdiutil attach -readwrite -noverify -noautoopen "$TMP_DMG" 2>/dev/null | awk '/Apple_HFS/ {print $1}')
MOUNT=/Volumes/PushScan
# Finder takes a moment to notice a new disk: wait for it (up to 15 seconds) before laying it out.
for _ in {1..30}; do
  [ "$(osascript -e 'tell application "Finder" to exists disk "PushScan"' 2>/dev/null)" = "true" ] && break
  sleep 0.5
done
# Lay out the window: 640 × 400, no toolbar, big icons placed on the background's flight path.
# The first time, macOS asks whether Terminal may control Finder.
if ! osascript <<'LAYOUT'
tell application "Finder"
  tell disk "PushScan"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 120, 840, 548}
    set viewOptions to icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 128
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "PushScan.app" of container window to {160, 175}
    set position of item "Applications" of container window to {480, 175}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
LAYOUT
then
  echo "Couldn't lay out the window (is Terminal allowed to control Finder?). The DMG will still work." >&2
fi
# The disk's own icon is the app icon. Set last, once Finder has finished with the window: an icon
# set before the layout was gone from the finished DMG. Finder can still be saving the window for a
# moment after it closes, and may clear the flag again, so set it and check, a few times if need be.
cp "$APP/Contents/Resources/PushScan.icns" "$MOUNT/.VolumeIcon.icns"
SetFile -c icnC "$MOUNT/.VolumeIcon.icns" 2>/dev/null || true
ICON=no
for _ in {1..10}; do
  sleep 1
  SetFile -a C "$MOUNT" 2>/dev/null || xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$MOUNT"
  sync
  if GetFileInfo -a "$MOUNT" 2>/dev/null | grep -q C; then ICON=yes; break; fi
done
if [ "$ICON" = yes ]; then echo "Disk icon: set"; else echo "Warning: the disk's custom icon didn't take." >&2; fi

# Unmount. Finder may still have the disk open for a second or two, so try again before forcing it.
for attempt in {1..10}; do
  hdiutil detach -quiet "$DEVICE" 2>/dev/null && break
  if [ "$attempt" = 10 ]; then hdiutil detach -quiet -force "$DEVICE"; else sleep 1; fi
done
OUT=$(mktemp -d)/$DMG
hdiutil convert -quiet "$TMP_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUT"
codesign --force --sign - "$OUT"
ditto --noextattr "$OUT" "$DMG"
echo "Made $PWD/$DMG"
