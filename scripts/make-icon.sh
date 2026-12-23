#!/bin/sh
# Rebuilds Resources/AppIcon.icns, the fallback icon for builds without Xcode, from the two Icon
# Composer documents in Resources/ (spec 0010). Run it by hand after changing the icon; with Xcode,
# build-app.sh compiles the adaptive icon itself.
# Needs Xcode (for Icon Composer's renderer). The .icns is kept in the repository, so building
# the app does not need this.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ICTOOL="$(dirname "$(xcode-select -p)")/Applications/Icon Composer.app/Contents/Executables/ictool"
[ -x "$ICTOOL" ] || { echo "Icon Composer's renderer was not found ($ICTOOL)." >&2; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swift "$ROOT/scripts/make-icon.swift" "$ICTOOL" "$ROOT/Resources" "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$ROOT/Resources/AppIcon.icns"
echo "Resources/AppIcon.icns rebuilt."
