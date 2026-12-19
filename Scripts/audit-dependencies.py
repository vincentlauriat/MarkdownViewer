#!/usr/bin/env python3
"""Fail when a bundled dependency has a known vulnerability (osv.dev)."""
import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
API = "https://api.osv.dev/v1/"


def fetch(path, body=None):
    request = urllib.request.Request(API + path, headers={"Content-Type": "application/json"},
                                     data=json.dumps(body).encode() if body else None)
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


components = json.loads((ROOT / "Scripts/web-sbom.json").read_text())["components"]
queries = [{"package": {"purl": item["purl"]}} for item in components if "purl" in item]
sparkle = re.search(r'sparkle-project/Sparkle\n +exactVersion: "([\d.]+)"', (ROOT / "project.yml").read_text())
if not queries or not sparkle:
    raise SystemExit("Cannot read the dependency versions")
queries.append({"package": {"ecosystem": "SwiftURL", "name": "github.com/sparkle-project/Sparkle"},
                "version": sparkle[1]})
# A release known to be vulnerable proves that the service really answers.
queries.append({"package": {"purl": "pkg:npm/dompurify@2.0.0"}})

results = [result.get("vulns", []) for result in fetch("querybatch", {"queries": queries})["results"]]
if len(results) != len(queries) or not results.pop():
    raise SystemExit("osv.dev did not report the control vulnerability: audit not reliable")
found = 0
for query, vulnerabilities in zip(queries, results):
    package = query["package"]
    print(package.get("purl") or f"{package['name']}@{query['version']}", "-", len(vulnerabilities), "known")
    for item in vulnerabilities:
        found += 1
        print("   ", item["id"], fetch("vulns/" + item["id"]).get("summary", ""))
sys.exit(1 if found else 0)
