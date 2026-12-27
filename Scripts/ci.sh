#!/bin/bash
# Continuous integration steps, run from a clean checkout: ./Scripts/ci.sh macos|ios
# Usually started on another Mac by Scripts/ci-remote.sh.
set -eo pipefail

mkdir -p ci-logs

# Runs a command with its whole output in a log; prints only the verdicts, or the errors when it fails.
step() {
  local name="$1"; shift
  local log="ci-logs/$name.log"
  echo "== $name"
  if "$@" > "$log" 2>&1 < /dev/null; then
    grep -E "^[[:space:]]*Executed [0-9]+ tests?|^\*\* " "$log" | tail -2 || true
  else
    grep -E "\.swift:[0-9]+(:[0-9]+)?: error:|^(xcodebuild|ld|error): |^Test Case .* failed|^\*\* " "$log" | tail -40 || tail -20 "$log"
    echo "FAILED: $name (whole log: $PWD/$log)"
    return 1
  fi
}

check_inventory() { python3 Scripts/web-sbom.py | diff -u Scripts/web-sbom.json -; }

build() {
  xcodebuild -project MarkdownViewer.xcodeproj -configuration Debug "$@"
}

# A blocked test is stopped and named. No simulator diagnosis after a failure: it takes over ten minutes.
TEST_OPTIONS=(-test-timeouts-enabled YES
  -default-test-execution-time-allowance 120
  -maximum-test-execution-time-allowance 120
  -collect-test-diagnostics never)

prepare() {
  step fetch-vendor ./Scripts/fetch-vendor.sh
  step inventory check_inventory
  step xcodegen xcodegen generate
}

macos() {
  step macos-build build -scheme MarkdownViewer -derivedDataPath build build
  # Its own folder: both apps are named MarkdownViewer.app.
  step mas-build build -scheme MarkdownViewerMAS -derivedDataPath build-mas CODE_SIGNING_ALLOWED=NO build
  step macos-test build -scheme MarkdownViewer -derivedDataPath build "${TEST_OPTIONS[@]}" test
}

ios() {
  local device state
  # The first iPhone of the most recent iOS.
  read -r device state < <(xcrun simctl list devices available --json | python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["devices"]
phones = [(tuple(map(int, r.rsplit("iOS-", 1)[1].split("-"))), d)
          for r, devices in runtimes.items() if "SimRuntime.iOS-" in r
          for d in devices if d["name"].startswith("iPhone")]
phone = max(phones, key=lambda p: p[0])[1]
print(phone["udid"], phone["state"])')
  step ios-build build -scheme MarkdownViewerIOS -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build-ios CODE_SIGNING_ALLOWED=NO build
  step ios-boot xcrun simctl bootstatus "$device" -b
  local result=0
  step ios-test build -scheme MarkdownViewerIOS -destination "id=$device" \
    -derivedDataPath build-ios "${TEST_OPTIONS[@]}" CODE_SIGNING_ALLOWED=NO test || result=$?
  # Leave the simulator as it was found.
  [ "$state" = Booted ] || xcrun simctl shutdown "$device" || true
  return $result
}

case "${1:-}" in
  macos) prepare; macos ;;
  ios) prepare; ios ;;
  *) echo "usage: $0 macos|ios" >&2; exit 64 ;;
esac
