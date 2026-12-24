#!/bin/sh
# Get the new version of the app, for one built from this clone: pull, quit it, build it and open it again.
#
#   scripts/upgrade.sh             everything
#   scripts/upgrade.sh --pulled    without the pull
#
# If the pull is refused, nothing is changed. If the build fails, the app of before is opened again.
set -u
cd "$(dirname "$0")/.." || exit 1

case "${1:-}" in
  "") git pull --ff-only --no-autostash || {
        echo "Not updated: git could not pull (its reason is above). Nothing was changed." >&2; exit 1; }
      exec /bin/sh scripts/upgrade.sh --pulled ;;  # the pull may have brought a newer version of this script
  --pulled) ;;
  -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
  *) echo "upgrade: unknown option $1 (see --help)" >&2; exit 2 ;;
esac

# The build replaces the app, so an open one is quit first; it asks before stopping unfinished work.
if pgrep -x OrionToolkit >/dev/null; then
  echo "Quitting the app..."
  osascript -e 'tell application id "com.orionplaybook.toolkit" to quit' >/dev/null 2>&1
  N=0
  while pgrep -x OrionToolkit >/dev/null && [ $N -lt 10 ]; do sleep 1; N=$((N + 1)); done
fi
if pgrep -x OrionToolkit >/dev/null; then
  echo "The app is still open: quit it and run this again." >&2
  exit 1
fi
scripts/build-app.sh --open && exit 0
[ ! -d "build/Orion Playbook Toolkit.app" ] || open "build/Orion Playbook Toolkit.app"
exit 1
