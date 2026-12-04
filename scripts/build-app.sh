#!/usr/bin/env bash
# Build Notch Reply and assemble an ad-hoc signed app bundle in dist/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
swift build -c "$CONFIG"

APP="$ROOT/dist/Notch Reply.app"

# Extended attributes (Finder info, resource forks) make codesign fail with
# "detritus not allowed". This checkout can sit in a synced folder whose file
# provider re-adds FinderInfo to dist/ the moment xattr clears it, so assemble
# and sign in a scratch directory outside the synced tree and copy the signed
# bundle in afterwards.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/notch-reply.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
STAGED="$STAGE/Notch Reply.app"
mkdir -p "$STAGED/Contents/MacOS" "$STAGED/Contents/Resources"

cp ".build/$CONFIG/NotchReply" "$STAGED/Contents/MacOS/NotchReply"
cp ".build/$CONFIG/notch" "$STAGED/Contents/MacOS/notch"
cp Packaging/Info.plist "$STAGED/Contents/Info.plist"
cp Packaging/AppIcon.icns "$STAGED/Contents/Resources/AppIcon.icns"

xattr -cr "$STAGED"
# Ad-hoc ("-") is correct for local builds. Set CODESIGN_IDENTITY to a
# "Developer ID Application: …" identity for a distributable, notarizable app.
IDENTITY="${CODESIGN_IDENTITY:--}"
codesign --force --deep --sign "$IDENTITY" "$STAGED"
codesign --verify --strict "$STAGED"

rm -rf "$APP"
mkdir -p "$ROOT/dist"
ditto "$STAGED" "$APP"

echo "Built $APP"
