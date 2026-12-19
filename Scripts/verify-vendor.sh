#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${1:-$ROOT/MarkdownViewer/Resources/web/vendor}"
# Verify the complete inventory, including additions, before bundling it.
if find . -type l -print -quit | grep -q .; then
  echo "Unexpected symlink in web dependencies" >&2
  exit 1
fi
diff -u <(cut -c67- "$ROOT/Scripts/vendor.sha256") <(find . -type f | LC_ALL=C sort)
shasum -a 256 -c "$ROOT/Scripts/vendor.sha256"
