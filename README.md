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
  - an agent picker — **Freebuff** or **Claude**. Opening the card or picking
    an agent types its command into the terminal and runs it, so the agent's
    own interface is already up in the panel. If a program is already running
    in the terminal the picker only switches the label and leaves it alone,
  - **a real terminal**: a login shell running in a pseudo-terminal, so
    history, tab completion, colours and TUI programs all behave normally,
  - **a resizable width**: drag the grip under the bottom-right corner, or use
    *Wider panel* / *Narrower panel* in the menu-bar menu. The terminal takes
    the extra columns, so long command lines stop wrapping; the width is
    remembered between launches, up to the screen edge,
  - **expand to a window**: the arrow in the top-right corner turns the panel
    into a regular resizable window — title bar, traffic lights, ⌘M, any size —
    with the same terminal, scrollback and running agent. The red close button
    (or the arrow again) folds it back into the notch, and the menu has
    *Expand terminal* / *Collapse terminal* for the same thing.
  - usage bars (session / week) for the selected agent,
  - an approval banner with **Approve** / **Deny** when an agent asks something.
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

# A plain yes/no approval: shows Approve / Deny in the panel
notch ask "Claude wants to run the migration" --from claude --approve

# Post a status line the panel shows
notch say "Harvested w_6ea4b3, 2 listings queued." --from claude

# Inspect / withdraw
notch status --from claude
notch dismiss --from claude
```

`ask` exits 0 with the human's answer on stdout, or 1 after the timeout. That
makes it usable straight from a hook or a wrapper script: whatever runs in the
terminal can block on a real approval dialog instead of a `read -p`.

## The terminal

The card hosts a `LocalProcessTerminalView` (SwiftTerm) rather than a text
field, so what you type runs in your own `$SHELL -l` inside a PTY: prompt,
history, completion and full-screen programs are the shell's, not something the
panel imitates. The shell starts the first time the card opens and keeps
running while the card is hidden; `exit` stops it and the next open starts a
fresh one.

Choosing an agent in the picker — or just opening the card — sends Ctrl-U and
then `claude` or `freebuff` to that shell, so the selected agent's TUI is
already running in the panel. Ctrl-U clears a half-typed line first. The picker
checks the shell's foreground children before typing: when another program owns
the terminal (an agent TUI, an editor, a running command) it does not type at
all, because those bytes would land in that program instead of the shell.

The shell starts in the directory it was last left in (read from the kernel,
saved as `shell.cwd`), so Claude reopens in the same project. That also keeps
macOS from asking for folder access: Claude indexing a project folder does not
touch Downloads or the Photos library, but Claude indexing your whole home
folder does. The first run has no remembered directory and starts in `~`; run
`cd` once in the card and every later launch starts there.

Expanding changes only the window: the shell and the agent keep running, so a
`claude` session opened in the notch continues in the big window and back.
While expanded the panel stops hiding on deactivate and behaves like a normal
window; the notch popover returns when it is collapsed.

Dragging the grip under the bottom-right corner widens the card; the terminal
gets the new columns and the width is saved (`card.width`). The card stays
anchored where it is until the robot is moved or reset. The same width can be
changed from *Wider panel* / *Narrower panel* in the menu-bar menu.

A pending question is answered from the approval banner, so the reply goes back
through `ask`. `notch next` still reads a message queue for scripts that want
one, but the panel no longer fills it now that typing happens in the shell.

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
so typing into the panel was previously impossible. While the panel is open the
app switches to the regular activation policy to take focus (and to give the
terminal the keyboard), then drops back to a menu-bar agent when it closes — no
Dock icon lingers. Borderless windows still have to override `canBecomeKey`,
which `KeyPanel` does.

## Limits

- "Open Freebuff" brings the desktop app forward; it cannot start a specific new
  conversation, because the app exposes no prompt entry point (`freebuff://`
  only handles lab-test links, and there is no local port or socket to drive).
- The question body caps at two lines.
- The card uses the popover material: `NSGlassEffectView` draws nothing inside a
  borderless transparent panel on this machine, so Liquid Glass is not used.
- Usage is only as fresh as the last `notch usage` call; nothing polls a quota.
- A card that pops up on its own cannot steal the keyboard: macOS only grants
  activation on real user input. A panel opened by a file-triggered approval
  shows the banner but leaves the terminal unfocused until you click into it;
  opening the card yourself (click the robot or press ⌃⌥R) focuses it at once.
- The shell is stopped when the app quits, not detached, so long-running
  commands started in the card end with it.
- The shell and the agent run inside Notch Reply's process tree, so macOS
  attributes their file access to Notch Reply. Claude indexing a folder it does
  not have access to makes macOS ask for that folder (Downloads, Photos, …).
  *Privacy settings (Full Disk Access)…* in the menu opens the pane where one
  grant stops the questions; without it, starting in a project folder instead
  of `~` keeps the agent away from the protected folders.
- The app is ad-hoc signed and this Mac has no code-signing identity, so every
  reinstall changes its identity and macOS may ask for those grants again.
