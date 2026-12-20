#!/usr/bin/env bash
# Build a Release MarkdownViewer.app, Developer ID sign with Hardened Runtime,
# notarize via Apple, staple the ticket, and package it as a distributable .dmg.
#
# ┌──────────────────────────────────────────────────────────────────────────┐
# │ SPARKLE SIGNING KEY — DO NOT REGENERATE                                    │
# │                                                                            │
# │ Updates are EdDSA-signed with the private key in the login keychain under  │
# │ account "MarkdownViewer" (used by sign_update below). Its public half is   │
# │ embedded in the app as SUPublicEDKey in project.yml:                       │
# │     9PD2SBwLL4XoycyAGzaE+gO7ctuxSfuFMMajiZdXhXQ=                           │
# │                                                                            │
# │ NEVER run `generate_keys` again or import a new key into this account, and │
# │ NEVER change SUPublicEDKey. Doing so makes every already-installed app     │
# │ reject all future auto-updates (it happened once: the original key         │
# │ L4A+SGmQtBLMr+d6XqA/6B9NwY4c89azkDETg5W5xfo= was overwritten and lost,     │
# │ forcing a one-time manual re-download for everyone on ≤ v0.8.0). Back this │
# │ key up (`generate_keys -x backup.txt --account MarkdownViewer`) somewhere  │
# │ safe so it can never be lost again.                                        │
# └──────────────────────────────────────────────────────────────────────────┘
#
# Usage: ./Scripts/release.sh <version>
#   e.g. ./Scripts/release.sh 0.5.1
#
# Prerequisites (one-time setup, see MEMORY.md):
#   - "Developer ID Application: Vincent LAURIAT (KFLACS69T9)" certificate in
#     the login keychain (created via Xcode → Settings → Accounts → Manage
#     Certificates).
#   - notarytool credentials stored under the keychain profile
#     "AppliMacVincentGithub" (used when no App Store Connect API key is set):
#       xcrun notarytool store-credentials "AppliMacVincentGithub" \
#         --apple-id "vincent@lauriat.fr" --team-id "KFLACS69T9"
#
# Override defaults if needed:
#   SIGNING_IDENTITY="Developer ID Application: …"  ./Scripts/release.sh 0.5.1
#   NOTARY_PROFILE="AppliMacVincentGithub"          ./Scripts/release.sh 0.5.1
#
# Outputs release/MarkdownViewer-<version>.dmg, fully notarized. The DMG and
# appcast.xml are only written once every check has passed. Release notes
# live in release/release-notes-<version>.md (write them before publishing).
# Does NOT push to GitHub — prints the suggested `gh release create` command.

set -euo pipefail

# Notary credentials: an App Store Connect API key (.p8) when NOTARY_KEY_ID, NOTARY_ISSUER_ID and
# NOTARY_KEY_PATH are set or read from ~/.config/notarytool/api-key.env (it survives a keychain
# reset); otherwise the keychain profile given as first argument. Usage: notary_run <profile> <args>
notary_run() {
  _np="$1"; shift
  _nf="${NOTARY_ENV_FILE:-$HOME/.config/notarytool/api-key.env}"
  if [ -z "${NOTARY_KEY_ID:-}" ] && [ -f "$_nf" ]; then . "$_nf"; fi
  if [ -n "${NOTARY_KEY_ID:-}" ]; then
    xcrun notarytool "$@" --key "${NOTARY_KEY_PATH/#\~/$HOME}" --key-id "$NOTARY_KEY_ID" --issuer "${NOTARY_ISSUER_ID:-}"
  else
    xcrun notarytool "$@" --keychain-profile "$_np"
  fi
}

VERSION="${1:?Usage: ./Scripts/release.sh <version>  (e.g. ./Scripts/release.sh 0.3.0)}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# 1. Sanity check: project.yml must declare the same MARKETING_VERSION
if ! grep -q "MARKETING_VERSION: \"$VERSION\"" project.yml; then
  echo "✗ MARKETING_VERSION in project.yml does not match $VERSION" >&2
  echo "  Found:" >&2
  grep "MARKETING_VERSION" project.yml | sed 's/^/    /' >&2
  echo "  Bump project.yml first, then re-run." >&2
  exit 1
fi

# 2. Vendor assets
VENDOR="$ROOT/MarkdownViewer/Resources/web/vendor"
if [ ! -f "$VENDOR/markdown-it.min.js" ]; then
  echo "→ Vendor assets missing, downloading…"
  "$ROOT/Scripts/fetch-vendor.sh"
fi
"$ROOT/Scripts/verify-vendor.sh"

# 3. Regenerate xcodeproj
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "✗ XcodeGen not installed. brew install xcodegen" >&2
  exit 1
fi
echo "→ xcodegen generate"
xcodegen generate >/dev/null

# 4. Build Release
# CODE_SIGNING_ALLOWED=NO works around the macOS Sequoia
# `com.apple.provenance` xattr that breaks ad-hoc codesign in CLI.
# We sign manually below after a clean xattr scrub.
echo "→ xcodebuild Release"
xcodebuild -project MarkdownViewer.xcodeproj \
  -scheme MarkdownViewer \
  -configuration Release \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  build 2>&1 | tail -5

APP="$ROOT/build/Build/Products/Release/MarkdownViewer.app"
if [ ! -d "$APP" ]; then
  echo "✗ Build did not produce $APP" >&2
  exit 1
fi

# Tool state (.omc, .DS_Store…) dropped in a source folder would ship with the app.
STRAY=$(cd "$APP" && find . \( -name '.?*' -o -path './Contents/Resources/*.json' \) -print)
if [ -n "$STRAY" ]; then
  echo "✗ Files that must not ship (remove them from the sources and from build/):" >&2
  echo "$STRAY" >&2
  exit 1
fi

# Sparkle compares <sparkle:version> against the running app's CFBundleVersion
# (a monotonically increasing build number), NOT against the marketing version.
# If we put "0.7.0" here while the installed app reports CFBundleVersion="1",
# Sparkle's standard comparator sees [0,7,0] < [1] and concludes "up to date".
# Read the number baked into the .app, and compare it with the feed
# that installed apps read, on main.
BUILD_NUMBER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
git fetch --quiet origin main
PUBLISHED_BUILD=$(git show FETCH_HEAD:appcast.xml | python3 -c '
import sys, xml.etree.ElementTree as ET
tag = "{http://www.andymatuschak.org/xml-namespaces/sparkle}version"
print(max(int(node.text) for node in ET.parse(sys.stdin.buffer).iter(tag)))
')
if ! [ "$BUILD_NUMBER" -gt "$PUBLISHED_BUILD" ]; then
  echo "✗ CFBundleVersion $BUILD_NUMBER is not a whole number above the published build $PUBLISHED_BUILD:" >&2
  echo "  Sparkle would never offer this version. Bump it in project.yml." >&2
  exit 1
fi

# 5. Stage to a clean directory, Developer ID sign with Hardened Runtime, package.
# Direct in-place codesign fails because Xcode's post-build `lsregister`
# adds `com.apple.provenance` xattrs, which `codesign --force` rejects with
# "resource fork, Finder information, or similar detritus not allowed".
# `ditto --noextattr` copies without xattrs and survives.
SIGNING_IDENTITY="${SIGNING_IDENTITY:-Developer ID Application: Vincent LAURIAT (KFLACS69T9)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-AppliMacVincentGithub}"

STAGING_DIR="$(mktemp -d)"
CHECK_MOUNT=""
detach_check_mount() {
  [ -n "$CHECK_MOUNT" ] || return 0
  hdiutil detach "$CHECK_MOUNT" -quiet || { sleep 3; hdiutil detach "$CHECK_MOUNT" -force -quiet; }
  CHECK_MOUNT=""
}
attach_check_mount() {
  CHECK_MOUNT="$(hdiutil attach -nobrowse -readonly -noautoopen "$DMG" | awk -F '\t' 'END {print $NF}')"
  [ -d "$CHECK_MOUNT" ] || { echo "✗ Could not mount $DMG" >&2; CHECK_MOUNT=""; return 1; }
}
cleanup() {
  detach_check_mount || true
  rm -rf "$STAGING_DIR"
}
trap cleanup EXIT
STAGING="$STAGING_DIR/MarkdownViewer.app"
echo "→ Staging to $STAGING_DIR"
ditto --norsrc --noextattr --noacl "$APP" "$STAGING"

# Apple's timestamp.apple.com is intermittently flaky — we've seen
# "A timestamp was expected but was not found." mid-pipeline several times.
# Retry up to 5 times with a short backoff before giving up.
codesign_ts() {
  local target="$1"
  shift
  local attempt
  for attempt in 1 2 3 4 5; do
    if codesign --force --options runtime --timestamp "$@" --sign "$SIGNING_IDENTITY" "$target" 2>&1; then
      return 0
    fi
    if [ "$attempt" -lt 5 ]; then
      echo "  ↻ codesign failed (attempt $attempt/5), retrying in 5s…"
      sleep 5
    fi
  done
  echo "✗ codesign $target failed after 5 attempts" >&2
  return 1
}

echo "→ Codesigning Sparkle.framework nested binaries (deepest first)"
SPARKLE_FW="$STAGING/Contents/Frameworks/Sparkle.framework"
SPARKLE_VER="$SPARKLE_FW/Versions/B"
codesign_ts "$SPARKLE_VER/Autoupdate"
codesign_ts "$SPARKLE_VER/XPCServices/Downloader.xpc" --preserve-metadata=entitlements
codesign_ts "$SPARKLE_VER/XPCServices/Installer.xpc"
codesign_ts "$SPARKLE_VER/Updater.app"
codesign_ts "$SPARKLE_FW"

# macOS ignores a Quick Look extension that is not sandboxed, and a new
# signature drops the entitlements unless they are passed again.
echo "→ Codesigning MarkdownViewerQL.appex"
APPEX="$STAGING/Contents/PlugIns/MarkdownViewerQL.appex"
codesign_ts "$APPEX" --entitlements "$ROOT/MarkdownViewerQL/MarkdownViewerQL.entitlements"

echo "→ Codesigning the app itself with Developer ID + Hardened Runtime"
codesign_ts "$STAGING"
codesign --verify --strict --deep "$STAGING"
if ! codesign -d --entitlements - --xml "$APPEX" 2>/dev/null | python3 -c '
import plistlib, sys
rights = plistlib.loads(sys.stdin.buffer.read())
sys.exit(not all(rights.get("com.apple.security." + key) for key in ("app-sandbox", "network.client")))
'; then
  echo "✗ The Quick Look extension lost its entitlements: it would not work" >&2
  exit 1
fi

# Work on a private copy: release/ only ever receives a DMG that passed everything.
RELEASE_DMG="$ROOT/release/MarkdownViewer-$VERSION.dmg"
DMG="$STAGING_DIR/MarkdownViewer-$VERSION.dmg"

# 5b. Build the DMG with a custom Finder layout: signed .app on the left,
# /Applications alias on the right, background image with an arrow between them.
DMG_BG="$STAGING_DIR/background.png"
"$ROOT/Scripts/make-dmg-background.swift" "$DMG_BG" >/dev/null

# dmgbuild and its two dependencies, installed once per requirements file into a
# private venv, every wheel checked against its pinned hash.
DMGBUILD_REQS="$ROOT/Scripts/dmgbuild-requirements.txt"
DMGBUILD_VENV="$ROOT/.dmgbuild-venv/$(shasum -a 256 "$DMGBUILD_REQS" | cut -c1-12)"
if [ ! -x "$DMGBUILD_VENV/bin/dmgbuild" ]; then
  echo "→ Installing dmgbuild (one-time)"
  python3 -m venv --clear "$DMGBUILD_VENV"
  "$DMGBUILD_VENV/bin/pip" install --quiet --disable-pip-version-check \
    --only-binary=:all: --require-hashes -r "$DMGBUILD_REQS"
fi

echo "→ Building $DMG with dmgbuild"
"$DMGBUILD_VENV/bin/dmgbuild" -s "$ROOT/Scripts/dmg-settings.py" \
  -D app="$STAGING" -D background="$DMG_BG" "MarkdownViewer $VERSION" "$DMG" >/dev/null

attach_check_mount
DMG_OK=1
for ITEM in .DS_Store .background.png Applications MarkdownViewer.app; do
  [ -e "$CHECK_MOUNT/$ITEM" ] || { echo "✗ DMG is missing $ITEM" >&2; DMG_OK=0; }
done
codesign --verify --strict --deep "$CHECK_MOUNT/MarkdownViewer.app" || DMG_OK=0
detach_check_mount
[ "$DMG_OK" = 1 ] || exit 1

# 6. Notarize the DMG with Apple, then staple the ticket so the app
# launches on machines without internet access.
echo "→ Submitting $DMG to Apple notary service (this takes 2–5 min)"
NOTARY_LOG="$STAGING_DIR/notary.log"
notary_run "$NOTARY_PROFILE" submit "$DMG" --wait 2>&1 | tee "$NOTARY_LOG"
if ! grep -Eq '^ *status: Accepted *$' "$NOTARY_LOG"; then
  echo "✗ Apple did not accept this DMG. Read the reasons with: notarytool log <id above>" >&2
  exit 1
fi

echo "→ Stapling notarization ticket to the DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "→ Checking the app with Gatekeeper"
attach_check_mount
spctl -a -t exec -vv "$CHECK_MOUNT/MarkdownViewer.app"
detach_check_mount

# 7. Sign the DMG with the Sparkle EdDSA key and generate / refresh
# `appcast.xml` so the in-app updater (Sparkle 2) can serve this version.
# Use the tools from the SwiftPM artifact already verified for this build.
SPARKLE_TOOLS="$ROOT/build/SourcePackages/artifacts/sparkle/Sparkle"
if [ ! -x "$SPARKLE_TOOLS/bin/sign_update" ]; then
  echo "Missing SwiftPM Sparkle signing tool" >&2
  exit 1
fi

echo "→ Signing $DMG with Sparkle EdDSA key"
# `sign_update` returns: sparkle:edSignature="..." length="<bytes>"
# (so we don't add `length=` ourselves on the <enclosure> — that would duplicate).
SPARKLE_SIG_LINE=$("$SPARKLE_TOOLS/bin/sign_update" --account "MarkdownViewer" "$DMG")

SIGNATURE=$(printf '%s' "$SPARKLE_SIG_LINE" | sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p')
test -n "$SIGNATURE"
"$SPARKLE_TOOLS/bin/sign_update" --account "MarkdownViewer" --verify "$DMG" "$SIGNATURE"

echo "→ Writing $ROOT/appcast.xml (sparkle:version=$BUILD_NUMBER, shortVersionString=$VERSION)"
PUB_DATE=$(date -R)
cat > "$STAGING_DIR/appcast.xml" <<APPCAST
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MarkdownViewer</title>
    <link>https://raw.githubusercontent.com/vincentlauriat/MarkdownViewer/main/appcast.xml</link>
    <description>MarkdownViewer release feed</description>
    <language>en</language>
    <item>
      <title>v$VERSION</title>
      <pubDate>$PUB_DATE</pubDate>
      <sparkle:version>$BUILD_NUMBER</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/vincentlauriat/MarkdownViewer/releases/tag/v$VERSION</sparkle:releaseNotesLink>
      <enclosure
        url="https://github.com/vincentlauriat/MarkdownViewer/releases/download/v$VERSION/MarkdownViewer-$VERSION.dmg"
        type="application/octet-stream"
        $SPARKLE_SIG_LINE />
    </item>
  </channel>
</rss>
APPCAST

# Everything passed: hand over the DMG and the matching feed together.
mkdir -p "$ROOT/release"
mv -f "$DMG" "$RELEASE_DMG"
mv -f "$STAGING_DIR/appcast.xml" "$ROOT/appcast.xml"

DMG_SIZE=$(ls -lh "$RELEASE_DMG" | awk '{print $5}')
echo ""
# Launch Services would open this build instead of the app in /Applications.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" || true
if pgrep -f "${APP:?}/Contents/MacOS" >/dev/null; then
  echo "⚠️  $APP is running: quit it, then delete it."
else
  rm -r "${APP:?}"
fi

echo "✅ Built, signed, notarized, stapled and Sparkle-signed: $RELEASE_DMG ($DMG_SIZE)"
echo "✅ appcast.xml written for v$VERSION"
echo ""
echo "Next steps to publish on GitHub, in this order (installed apps read appcast.xml from main):"
echo "  1. gh release create v$VERSION ./release/MarkdownViewer-$VERSION.dmg --title \"v$VERSION\" --notes-file release/release-notes-$VERSION.md"
echo "  2. then land appcast.xml on main through a pull request ('docs: appcast for v$VERSION')"
echo ""
echo "After both, Sparkle clients on older versions will be offered the update on next check."
