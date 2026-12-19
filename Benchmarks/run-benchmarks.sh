#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/analysis"; rmdir "$work"' EXIT
swiftc -O -module-cache-path "${TMPDIR:-/tmp}/mdviewer-benchmark-cache" \
  MarkdownViewer/Sources/Shared/WebPipeline.swift \
  MarkdownViewer/Sources/MarkdownOutline.swift Benchmarks/main.swift -o "$work/analysis"
"$work/analysis"
