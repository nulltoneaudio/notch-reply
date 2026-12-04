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
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
</dict>
</plist>
PLIST_EOF

# Reload cleanly: stop the running copy, then let launchd own it from now on.
pkill -f "$DEST/Contents/MacOS/NotchReply" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true

# bootout says nothing about when the job is really gone; bootstrapping too
# early fails with "Input/output error". Wait for the label to disappear.
for _ in $(seq 1 50); do
    if ! launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then break; fi
    sleep 0.1
done

if ! launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null; then
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    sleep 1
    launchctl bootstrap "gui/$(id -u)" "$PLIST"
fi
launchctl kickstart -k "gui/$(id -u)/$LABEL"

echo "==> cli"
CLI_LINK="$(brew --prefix 2>/dev/null || echo /opt/homebrew)/bin/notch"
ln -sf "$DEST/Contents/MacOS/notch" "$CLI_LINK"
echo "    $CLI_LINK -> $DEST/Contents/MacOS/notch"

echo "==> running"
pgrep -fl "NotchReply" || echo "not running (check: launchctl print gui/$(id -u)/$LABEL)"
