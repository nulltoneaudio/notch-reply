#!/usr/bin/env bash
# Build a distributable release into dist/: a drag-to-install disk image, a zip
# of the same bundle, and SHA-256 checksums.
#
# The build is ad-hoc signed by default. For a release other people can open
# without a Gatekeeper prompt, export a Developer ID identity and notarize:
#   export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

./scripts/build-app.sh release

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Packaging/Info.plist)"
NAME="Notch-Reply-$VERSION"
APP="dist/Notch Reply.app"
[ -d "$APP" ] || { echo "build-app.sh did not produce $APP" >&2; exit 1; }

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/notch-package.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

DMGROOT="$STAGE/dmg"
mkdir -p "$DMGROOT"
ditto "$APP" "$DMGROOT/Notch Reply.app"
cp Packaging/INSTALL.txt "$DMGROOT/Install.txt"
ln -s /Applications "$DMGROOT/Applications"
# A checkout inside a synced folder (Desktop, iCloud Drive) gets FinderInfo
# re-attached to dist/ the moment it is cleared. Clear it on the copy that is
# actually shipped, and verify that copy, not the one in the synced tree.
xattr -cr "$DMGROOT/Notch Reply.app"

if [ -n "${CODESIGN_IDENTITY:-}" ] && [ "${CODESIGN_IDENTITY}" != "-" ]; then
    echo "==> signing the packaged bundle"
    codesign --force --deep --options runtime --timestamp \
        --sign "$CODESIGN_IDENTITY" "$DMGROOT/Notch Reply.app"
fi

echo "==> dmg"
rm -f "dist/$NAME.dmg" "dist/$NAME.zip"
hdiutil create -quiet -volname "Notch Reply $VERSION" \
    -srcfolder "$DMGROOT" -fs HFS+ -format UDZO -ov "dist/$NAME.dmg"

echo "==> zip"
ditto -c -k --keepParent "$DMGROOT/Notch Reply.app" "dist/$NAME.zip"

echo "==> verify"
codesign --verify --strict "$DMGROOT/Notch Reply.app"
hdiutil verify "dist/$NAME.dmg" >/dev/null

echo "==> checksums"
(cd dist && shasum -a 256 "$NAME.dmg" "$NAME.zip" > "SHA256SUMS-$VERSION.txt" \
    && cat "SHA256SUMS-$VERSION.txt")

echo
echo "dist/$NAME.dmg  ($(du -h "dist/$NAME.dmg" | cut -f1))"
echo "dist/$NAME.zip"
if [ -z "${CODESIGN_IDENTITY:-}" ] || [ "${CODESIGN_IDENTITY}" = "-" ]; then
    echo "Ad-hoc signed and not notarized: recipients must right-click > Open once."
fi
