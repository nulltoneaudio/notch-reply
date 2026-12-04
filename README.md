# Freebuff robot

A pixel robot that lives at the top edge of the screen, just left of the dynamic
island, and opens a mini Freebuff panel when clicked.

Alcove has no extension surface — no Shortcuts actions, no scripting dictionary,
no inbound XPC, no notification listener — so nothing can be drawn inside it.
The robot sits beside the island instead and never covers it.

## What it does

- **Hangs permanently.** Only his legs and feet show at the edge, as if he is
  standing just out of sight above the screen.
- **Slides down on hover** to reveal the whole robot.
- **Click it** (or press **⌃⌥R**) for the mini panel:
  - the latest status line from the agent,
  - the open question with one-click options to approve or decline,
  - a text field to ask something or answer in your own words,
  - **Open Freebuff** to bring the full app forward.

Idle, the panel is ordered out entirely; the robot is the only thing on screen.

## How the agent talks to it

JSON files in `~/.notch-reply/`, written atomically, so either side can restart.

```sh
# Ask and block until answered (prints the answer)
notch ask "Publish w_6ea4b3 now?" --options "Yes,Not yet" --timeout 300

# Post a status line the panel shows
notch say "Harvested w_6ea4b3, 2 listings queued."

# Inspect / withdraw
notch status
notch dismiss
```

## Build and install

```sh
./scripts/install.sh     # builds, installs to /Applications, registers login item
./scripts/build-app.sh   # build only -> dist/Notch Reply.app
```

`install.sh` writes `~/Library/LaunchAgents/app.freebuff.notchreply.plist`
(`RunAtLoad`, no `KeepAlive`), so the robot comes back on every login but stays
quit if you choose to quit it.

`notch` is bundled at `Notch Reply.app/Contents/MacOS/notch` and symlinked to
`/opt/homebrew/bin/notch`.

## Limits

- "Open Freebuff" brings the desktop app forward; it cannot start a specific new
  conversation, because the app exposes no prompt entry point (`freebuff://`
  only handles lab-test links, and there is no local port or socket to drive).
- The question body caps at two lines.
- The card uses the popover material: `NSGlassEffectView` draws nothing inside a
  borderless transparent panel on this machine, so Liquid Glass is not used.
