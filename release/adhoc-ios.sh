#!/bin/bash
# Builds an ad hoc iOS IPA for every device registered in the developer
# account and publishes it, with an install page, on GitHub Pages
# (https://prietus.github.io/yggapp/ios/, branch gh-pages).
#
# Runs locally: Xcode's automatic signing regenerates the ad hoc profiles so
# they include newly registered devices. To add a tester, register their UDID
# at developer.apple.com → Devices, then run this script again.
#
# Optional: VERSION (default: latest v* tag), BUILD_NUMBER (default: timestamp),
# NO_PUSH=1 to build and update the local gh-pages worktree without pushing.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${VERSION:-$(git describe --tags --abbrev=0 | sed 's/^v//')}
BUILD_NUMBER=${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}
OUT=build/adhoc
PAGES=build/pages

step() { printf '\n== %s\n' "$*"; }

step "yggkit and project"
./build-yggkit.sh
xcodegen generate --quiet

step "Archive YggApp $VERSION ($BUILD_NUMBER)"
rm -rf "$OUT" && mkdir -p "$OUT"
if ! xcodebuild archive -project YggApp.xcodeproj -scheme YggApp -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$OUT/YggApp.xcarchive" \
    -derivedDataPath build -allowProvisioningUpdates \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" > "$OUT/archive.log" 2>&1; then
  grep -E ': error: ' "$OUT/archive.log" >&2 || tail -40 "$OUT/archive.log" >&2
  exit 1
fi

step "Export ad hoc IPA"
if ! xcodebuild -exportArchive -archivePath "$OUT/YggApp.xcarchive" \
    -exportOptionsPlist release/ExportOptions-adhoc.plist -exportPath "$OUT/export" \
    -allowProvisioningUpdates > "$OUT/export.log" 2>&1; then
  grep -iE 'error' "$OUT/export.log" >&2 || tail -40 "$OUT/export.log" >&2
  exit 1
fi

# How many devices the build will install on.
TMP=$(mktemp -d)
unzip -q "$OUT/export/YggApp.ipa" -d "$TMP"
DEVICES=$(security cms -D -i "$TMP/Payload/YggApp.app/embedded.mobileprovision" \
  | python3 -c 'import plistlib,sys; print(len(plistlib.loads(sys.stdin.buffer.read()).get("ProvisionedDevices",[])))')
rm -rf "$TMP"
echo "ad hoc build for $DEVICES registered devices"

step "Update GitHub Pages"
if [ ! -d "$PAGES/.git" ] && [ ! -f "$PAGES/.git" ]; then
  git fetch -q origin gh-pages
  git worktree add -q "$PAGES" gh-pages
fi
git -C "$PAGES" pull -q --ff-only origin gh-pages
cp "$OUT/export/YggApp.ipa" "$OUT/export/manifest.plist" "$PAGES/ios/"
sed -i '' -E "s/version [0-9][0-9.]*<\/p>/version $VERSION<\/p>/" "$PAGES/ios/index.html"
git -C "$PAGES" add -A
if git -C "$PAGES" diff --cached --quiet; then
  echo "nothing changed"
  exit 0
fi
git -C "$PAGES" commit -q -m "iOS ad hoc build $VERSION ($BUILD_NUMBER), $DEVICES devices"
if [ "${NO_PUSH:-0}" = 1 ]; then
  echo "NO_PUSH=1: committed in $PAGES, not pushed"
else
  git -C "$PAGES" push -q origin gh-pages
  echo "published: https://prietus.github.io/yggapp/ios/"
fi
