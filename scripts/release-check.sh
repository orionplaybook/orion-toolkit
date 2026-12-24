#!/bin/sh
# Check memory and security of one tool, or of the app, before a release.
#   scripts/release-check.sh FOLDER [--live] [--config FILE]
#   scripts/release-check.sh --app
# FOLDER's server must be running: it is never started or stopped, but it gets about 1,500 requests, and
# real jobs with --live. --config names the settings of a second copy to check instead.
DIR="$(cd "$(dirname "$0")" && pwd)"
exec /usr/bin/env python3 -I "$DIR/release_check.py" "$@"
