#!/usr/bin/env bash
# Usage: ./Scripts/check-bundle.sh <path to a built .app, macOS or iOS>
# Fails when local tool files (.omc, .DS_Store…) dropped in a source folder were copied
# into the app. None of the app's own resources use these extensions.
set -euo pipefail

cd "${1:?Usage: ./Scripts/check-bundle.sh <app>}"
STRAY=$(find . \( -name '.?*' -o -name '*.json' -o -name '*.jsonl' -o -name '*.md' -o -name '*.log' \) -print)
if [ -n "$STRAY" ]; then
  echo "✗ Files that must not ship (remove them from the sources and from build/):" >&2
  echo "$STRAY" >&2
  exit 1
fi
