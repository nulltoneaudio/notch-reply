# Notch Reply

A pixel robot that lives at the top edge of the screen and opens a mini panel
when clicked — a two-way channel between you and the coding agents running in
your terminal.

Alcove has no extension surface — no Shortcuts actions, no scripting dictionary,
no inbound XPC, no notification listener — so nothing can be drawn inside it.
The robot sits beside the island instead and never covers it.

## What it does

- **Hangs permanently**, left of the notch. Only his legs and feet show at the
  edge, as if he is standing just out of sight above the screen.
- **Slides down on hover** to reveal the whole robot.
- **Draggable**: *Move robot…* in the menu-bar menu unlocks it — drag it
  anywhere along the top edge, then *Lock robot position* so clicks open the
  panel again. *Reset robot position* puts it back at the default spot.
- **Click it** (or press **⌃⌥R**) for the panel:
  - an agent picker — **Freebuff** or **Claude**,
  - the latest status line from that agent,
  - its open question with one-click options, or free text for an answer,
  - usage bars (session / week) for the selected agent,
  - a text field to ask something or reply in your own words.
- Idle, the panel is ordered out entirely; the robot is the only thing on screen.

Both agents get their own channel, so a question from Claude never overwrites one
from Freebuff. When an agent asks, the panel pops and the picker follows the
agent that is asking; a pending question stays up even if you click into the
terminal to read it.

## How an agent talks to the panel

Everything is plain JSON in `~/.notch-reply/`, written atomically, so either side
can restart without a socket. Each agent has its own files (`ask-freebuff.json`,
`ask-claude.json`, …).

```sh
# Ask and block until answered (prints the answer) — Freebuff by default
notch ask "Publish w_6ea4b3 now?" --options "Yes,Not yet" --timeout 300
notch ask "Ship the release?" --from claude --options "Yes,No"

# Post a status line the panel shows
notch say "Harvested w_6ea4b3, 2 listings queued." --from claude

# Inspect / withdraw
notch status --from claude
notch dismiss --from claude
```

`ask` exits 0 with the human's answer on stdout, or 1 after the timeout. That
makes it usable straight from a hook or a wrapper script: whatever runs in the
terminal can block on a real approval dialog instead of a `read -p`.

## How the panel talks to an agent

Text typed in the panel while nothing is pending is queued for the selected
agent and picked up by that agent's loop:

```sh
# Block up to 5 minutes for something typed in the panel for Claude
message=$(notch next --from claude --wait 300) || exit 0
echo "human says: $message"
```

A pending question is answered directly (the reply goes back through `ask`), so
`next` only carries free-form messages.

## Usage bars

There is no public API for either product's quota, so the panel never invents
numbers. It shows dashes until something pushes real values in:

```sh
notch usage --from claude --session 62 --week 31 \
            --session-reset "2h 10m" --week-reset "4d"
notch usage --from freebuff --session 18 --week 44
notch usage --from claude --clear
```

A statusline or hook that does know the numbers can call `notch usage` and the
open panel picks it up within half a second. Bars turn amber at 70% and red at
90%; the value text is tinted to match.

## Build and install

```sh
./scripts/install.sh     # builds, installs to /Applications, registers login item, links the CLI
./scripts/build-app.sh   # build only -> dist/Notch Reply.app
```

`install.sh` writes `~/Library/LaunchAgents/app.freebuff.notchreply.plist` with
`RunAtLoad` and `KeepAlive { SuccessfulExit: false }`: the robot starts at login
and is restarted if it crashes, but stays quit if you choose to quit it. The
script also symlinks `notch` into your Homebrew bin.

`notch` is bundled at `Notch Reply.app/Contents/MacOS/notch`.

## Why the panel becomes a regular app

A LaunchAgent cannot activate itself, and a borderless panel cannot become key,
so the composer was previously impossible to type into. While the panel is open
the app switches to the regular activation policy to take focus, then drops back
to a menu-bar agent when it closes — no Dock icon lingers. Borderless windows
still have to override `canBecomeKey`, which `KeyPanel` does.

## Limits

- "Open Freebuff" brings the desktop app forward; it cannot start a specific new
  conversation, because the app exposes no prompt entry point (`freebuff://`
  only handles lab-test links, and there is no local port or socket to drive).
- The question body caps at two lines.
- The card uses the popover material: `NSGlassEffectView` draws nothing inside a
  borderless transparent panel on this machine, so Liquid Glass is not used.
- Usage is only as fresh as the last `notch usage` call; nothing polls a quota.
- A card that pops up on its own cannot steal the keyboard: macOS only grants
  activation on real user input. It shows `Click here to type…` until you click
  it. Opening the card yourself (click the robot or press ⌃⌥R) focuses the field
  immediately.
