#!/bin/sh
# Build "Orion Playbook Toolkit.app" into build/ and sign it to run on this Mac.
#
#   scripts/build-app.sh [--debug] [--test] [--open]
#
# --test builds "Orion Toolkit Test" instead, to try changes: it has settings of its own and never uses the Keychain.
# Signing, with the hardened runtime: $ORION_SIGN_IDENTITY when set ("-" for ad hoc); else the
# first valid "Apple Development" certificate in the Keychain, else the first "Developer ID
# Application" one, so each rebuild keeps one identity and the Keychain trusts it across rebuilds; else ad hoc ("Sign to Run Locally"). scripts/build-release.sh signs and
# notarizes a release. Run it outside Claude Code's sandbox: the sandbox blocks the compiler's caches.
set -eu

CONFIG=release
OPEN=0
TEST=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --open) OPEN=1 ;;
    --test) TEST=1 ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "build-app: unknown option $arg" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="$(cat VERSION)"
BUILD="$(date +%Y%m%d%H%M)"

# The Command Line Tools have Swift, but not the part of SwiftUI the app needs.
if ! xcrun --find actool >/dev/null 2>&1; then
  echo "build-app: this needs Xcode (free, in the App Store), not only the Command Line Tools." >&2
  echo "If Xcode is installed: sudo xcode-select -s /Applications/Xcode.app" >&2
  exit 1
fi

echo "Building ($CONFIG)..."
swift build -c "$CONFIG" --product OrionToolkit
BIN="$(swift build -c "$CONFIG" --product OrionToolkit --show-bin-path)/OrionToolkit"

NAME="Orion Playbook Toolkit"; EXE=OrionToolkit
[ "$TEST" -eq 0 ] || { NAME="Orion Toolkit Test"; EXE=OrionToolkitTest; }  # upgrade.sh looks for OrionToolkit
# Made beside the one that is there, which is replaced only once this one is signed.
mkdir -p "$ROOT/build"
NEW="$(mktemp -d "$ROOT/build/.new.XXXXXX")"
ICON="$(mktemp -d)"
trap 'rm -rf "$ICON" "$NEW"' EXIT
APP="$NEW/$NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXE"
# Its debug symbols name the folders of the Mac it was built on.
[ "$CONFIG" != release ] || strip -S "$APP/Contents/MacOS/$EXE" 2>/dev/null
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
if [ "$TEST" -eq 1 ]; then
  for SET in "CFBundleIdentifier com.orionplaybook.toolkit.test" "CFBundleExecutable $EXE" "CFBundleName $NAME" "CFBundleDisplayName $NAME"; do
    /usr/libexec/PlistBuddy -c "Set :$SET" "$APP/Contents/Info.plist"
  done
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"
# The adaptive icon (default, dark, clear, tinted) is compiled from its Icon Composer document by
# Xcode's actool. Without Xcode the app gets the prebuilt one, which does not adapt (spec 0010).
if xcrun actool Resources/AppIcon.icon --compile "$ICON" --platform macosx \
     --minimum-deployment-target 26.0 --app-icon AppIcon \
     --output-partial-info-plist "$ICON/partial.plist" >"$ICON/actool.log" 2>&1 && [ -s "$ICON/Assets.car" ]; then
  cp "$ICON/Assets.car" "$ICON/AppIcon.icns" "$APP/Contents/Resources/"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist"
else
  echo "Could not compile the adaptive icon (it needs Xcode): using the prebuilt Resources/AppIcon.icns."
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

if [ -n "${ORION_SIGN_IDENTITY:-}" ]; then
  IDENTITY="$ORION_SIGN_IDENTITY"
else
  for KIND in "Apple Development" "Developer ID Application"; do
    IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
      | sed -n "s/^ *[0-9][0-9]*) [0-9A-F]\{40\} \"\($KIND: .*\)\"\$/\1/p" | head -1)
    [ -z "$IDENTITY" ] || break
  done
  IDENTITY="${IDENTITY:--}"
fi
codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
rm -rf "$ROOT/build/$NAME.app"
mv "$APP" "$ROOT/build/$NAME.app"
APP="$ROOT/build/$NAME.app"
if [ "$IDENTITY" = "-" ]; then
  echo "Signed to run locally (ad hoc)."
else
  echo "Signed with: $IDENTITY"
fi
echo "Built: $APP"
[ "$OPEN" -eq 1 ] && open "$APP"
exit 0
