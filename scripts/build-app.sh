#!/usr/bin/env bash
# Build Notch Reply and assemble an ad-hoc signed app bundle in dist/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
swift build -c "$CONFIG"

APP="$ROOT/dist/Notch Reply.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp ".build/$CONFIG/NotchReply" "$APP/Contents/MacOS/NotchReply"
cp ".build/$CONFIG/notch" "$APP/Contents/MacOS/notch"
cp Packaging/Info.plist "$APP/Contents/Info.plist"

# Extended attributes (Finder info, resource forks) make codesign fail with
# "detritus not allowed", so clear them before signing.
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
codesign --verify --strict "$APP"

echo "Built $APP"
