#!/usr/bin/env bash
# Build, install to /Applications, and register a login item so the robot is
# there from boot.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="Notch Reply"
DEST="/Applications/$APP_NAME.app"
LABEL="app.freebuff.notchreply"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

./scripts/build-app.sh

echo "==> installing to $DEST"
rm -rf "$DEST"
ditto "dist/$APP_NAME.app" "$DEST"
xattr -cr "$DEST"
codesign --verify --strict "$DEST"

echo "==> login item"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DEST/Contents/MacOS/NotchReply</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
</dict>
</plist>
PLIST_EOF

# Reload cleanly: stop the running copy, then let launchd own it from now on.
pkill -f "$DEST/Contents/MacOS/NotchReply" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl kickstart -k "gui/$(id -u)/$LABEL"

echo "==> running"
pgrep -fl "NotchReply" || echo "not running (check: launchctl print gui/$(id -u)/$LABEL)"
