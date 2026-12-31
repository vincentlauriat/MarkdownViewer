#!/usr/bin/env python3
"""Emit a CycloneDX inventory of the web packages embedded in both targets."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parent
script = (root / "fetch-vendor.sh").read_text()
versions = dict(re.findall(r'^([A-Z_]+)="([0-9.]+)"$', script, re.MULTILINE))
names = {
    "MARKDOWN_IT": "markdown-it",
    "MIT_TASKLISTS": "markdown-it-task-lists",
    "MIT_FOOTNOTE": "markdown-it-footnote",
    "HLJS": "highlight.js",
    "KATEX": "katex",
    "MERMAID": "mermaid",
    "GH_MD_CSS": "github-markdown-css",
    "DOMPURIFY": "dompurify",
}
if set(versions) != set(names):
    raise SystemExit("Check fetch-vendor.sh versions and SBOM entries")
components = [
    {"type": "library", "name": name, "version": versions[key],
     "purl": f"pkg:npm/{name}@{versions[key]}"}
    for key, name in names.items()
]
for line in (root / "vendor.sha256").read_text().splitlines():
    digest, filename = line.split("  ", 1)
    components.append({"type": "file", "name": filename,
                       "hashes": [{"alg": "SHA-256", "content": digest}]})
print(json.dumps({"bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
                  "components": components}, indent=2))
