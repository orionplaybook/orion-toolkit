#!/bin/sh
# Check a tool folder against the Orion Playbook tool contract (docs/TOOL-CONTRACT.md).
#   scripts/check-tool.sh [--static] [--timeout SECONDS] FOLDER
# Runs only read-only commands of the tool; --static runs none. Exit 1 if a check failed.
DIR="$(cd "$(dirname "$0")" && pwd)"
exec /usr/bin/env python3 -I "$DIR/check_tool.py" "$@"
