#!/bin/sh
# Build the app for others: signed with a Developer ID certificate, notarized by Apple, in a disk image.
#
#   scripts/build-release.sh
#
# Needs a "Developer ID Application" certificate in the Keychain, and once, typed by hand:
#   xcrun notarytool store-credentials orion-toolkit --apple-id <address> --team-id <team>
# Both stay in the Keychain. $ORION_NOTARY_PROFILE names another profile. The app is uploaded to
# Apple's notary service and nowhere else; publishing the disk image is a separate step. Any failure stops it.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PROFILE="${ORION_NOTARY_PROFILE:-orion-toolkit}"
NAME="Orion Playbook Toolkit"
VERSION="$(cat VERSION)"
OUT="$ROOT/build/release"
DMG="$OUT/Orion-Playbook-Toolkit-$VERSION.dmg"

IDENTITY=$(security find-identity -v -p codesigning \
  | sed -n 's/^ *[0-9][0-9]*) \([0-9A-F]\{40\}\) "Developer ID Application: .*"$/\1/p' | head -1)
[ -n "$IDENTITY" ] || { echo "build-release: no Developer ID Application certificate in the Keychain." >&2; exit 1; }

ORION_SIGN_IDENTITY="$IDENTITY" scripts/build-app.sh
rm -rf "$OUT"
mkdir -p "$OUT"
APP="$OUT/$NAME.app"
ditto "build/$NAME.app" "$APP"
if grep -rlaF -e "$HOME/" -e "$ROOT/" "$APP" || grep -rlaE '/Users/[A-Za-z]' "$APP"; then echo "build-release: the app holds a path of this Mac (above)." >&2; exit 1; fi
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"

notarize() {  # file: sends it to Apple and waits for the answer
  echo "Notarizing $(basename "$1") (usually a few minutes)..."
  xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait | tee "$OUT/notary.log"
  grep -q 'status: Accepted' "$OUT/notary.log" || {
    echo "build-release: Apple did not accept it: xcrun notarytool log <id> --keychain-profile $PROFILE" >&2; exit 1; }
  rm "$OUT/notary.log"
}

# The app first, so that it carries Apple's ticket itself once it is copied out of the disk image.
ditto -c -k --keepParent "$APP" "$OUT/app.zip"
notarize "$OUT/app.zip"
rm "$OUT/app.zip"
xcrun stapler staple -q "$APP"

# The disk image: the app beside a link to Applications.
STAGE="$OUT/stage"
mkdir "$STAGE"
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW "$OUT/rw.dmg"
rm -rf "$STAGE"
MOUNT="$(hdiutil attach -readwrite -noverify -noautoopen "$OUT/rw.dmg" | sed -n 's#^.*\(/Volumes/.*\)$#\1#p' | tail -1)"
[ -n "$MOUNT" ] || { echo "build-release: the disk image did not open." >&2; exit 1; }
trap 'hdiutil detach -quiet "$MOUNT" 2>/dev/null || true' EXIT
# Finder arranges the window; macOS may ask once to allow it. Without it the image works, less tidily.
osascript - "$(basename "$MOUNT")" "$NAME.app" <<'OSA' >/dev/null || echo "Finder did not arrange the window: the image works, less tidily."
on run {volume, appName}
  with timeout of 40 seconds
    tell application "Finder" to tell disk volume
      open
      tell container window
        set current view to icon view
        set toolbar visible to false
        set statusbar visible to false
        set bounds to {200, 200, 740, 540}
      end tell
      set arrangement of icon view options of container window to not arranged
      set icon size of icon view options of container window to 128
      set position of item appName to {140, 150}
      set position of item "Applications" to {400, 150}
      update without registering applications
      delay 1
      close
    end tell
  end timeout
end run
OSA
sync
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes"
hdiutil detach -quiet "$MOUNT"
trap - EXIT
hdiutil convert -quiet "$OUT/rw.dmg" -format UDZO -o "$DMG"
rm "$OUT/rw.dmg"
codesign --timestamp --sign "$IDENTITY" "$DMG"
notarize "$DMG"
xcrun stapler staple -q "$DMG"

xcrun stapler validate -q "$APP"
xcrun stapler validate -q "$DMG"
spctl --assess --type execute -vv "$APP"
spctl --assess --type open --context context:primary-signature -vv "$DMG"
(cd "$OUT" && shasum -a 256 "$(basename "$DMG")")
echo "Ready: $DMG"
