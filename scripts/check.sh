#!/bin/sh
# The gate: run before every commit that changes code.
#
#   scripts/check.sh [--tools]
#
# Runs the Python tests (contract checker), the Swift build and tests, and builds the app.
# With --tools, also checks every known tool found next to this folder against the contract
# (read-only commands only). Run it outside Claude Code's sandbox: the sandbox blocks the
# Swift compiler's caches.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
TOOLS=0
[ "${1:-}" = "--tools" ] && TOOLS=1

step() { printf '\n== %s\n' "$1"; }

step "Logo files"
# Spec 0010: only the finished icon is kept; logo files never enter the repository.
# Any picture or vector file outside the icon's own documents fails, whatever its name, and so
# does any file, binary included, that carries the logo's provenance metadata (C2PA).
ICON='^\./Resources/(AppIcon(Small)?\.icon/|AppIcon\.icns$)'
LOGO=$(find . \( -path ./.build -o -path ./build -o -path ./.git \) -prune -o -type f \( -iname '*logo*' \
  -o -iname '*.svg' -o -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.heic' -o -iname '*.pdf' \
  -o -iname '*.ai' -o -iname '*.eps' -o -iname '*.psd' -o -iname '*.webp' -o -iname '*.icns' -o -iname '*.tif*' \) -print \
  | grep -v -E "$ICON" || true)
TAGGED=$(grep -rla -i -e 'c2pa' -e 'Orion Playbook logo' . --exclude-dir=.build --exclude-dir=build \
  --exclude-dir=.git --exclude-dir=specs | grep -v -E '^\./scripts/check\.sh$' || true)
LOGO="$LOGO$TAGGED"
if [ -n "$LOGO" ]; then echo "$LOGO" >&2; echo "A logo file is in the repository (spec 0010)." >&2; exit 1; fi
echo "Only the finished icon."

step "Contract checker tests (Python)"
python3 -m unittest discover -s Tests/contract

step "Swift tests"
swift test 2>&1 | grep -E "Test run with|✘|error:" || true
swift test >/dev/null 2>&1 || { echo "Swift tests failed: run 'swift test' to see why." >&2; exit 1; }

step "App build"
scripts/build-app.sh >/dev/null
echo "build/Orion Playbook Toolkit.app built and signed."

if [ "$TOOLS" -eq 1 ]; then
  for t in tts-stt-voice-server image-gen-server decision-mcp-server benchmark-local-llms; do
    if [ -d "../$t" ]; then
      step "Contract: $t"
      scripts/check-tool.sh "../$t" || FAILED=1
    fi
  done
  [ "${FAILED:-0}" -eq 0 ] || { echo "A tool does not follow the contract." >&2; exit 1; }
fi
printf '\nAll checks passed.\n'
