#!/usr/bin/env bash
# Regenerate the README screenshots. Each PNG is rendered from the app's own
# view hierarchy (RobotView + the real card, with a live shell prompt), so the
# images cannot drift away from what ships.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c release >/dev/null
BIN="$ROOT/.build/release/NotchReply"
mkdir -p docs/images

"$BIN" --snapshot docs/images/card-freebuff.png --agent freebuff
"$BIN" --snapshot docs/images/card-claude.png --agent claude
"$BIN" --snapshot docs/images/card-terminal.png --agent terminal
"$BIN" --snapshot-hero docs/images/hero.png --agent claude

echo "wrote docs/images/*.png"
