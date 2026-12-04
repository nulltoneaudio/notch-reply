# Notch Reply

**A pixel robot that lives at the top edge of your screen and opens a mini
terminal for whichever coding agent you are running — Claude, Freebuff, Copilot,
Codex, Gemini, Cursor or OpenCode — each in its own tab, each in its own shell.**

![Notch Reply](docs/images/hero.png)

macOS 14+ · Apple silicon or Intel · one small menu-bar app, no server, no account.

---

## Why

Coding agents live in terminals, and terminals are usually behind whatever you are
actually looking at. Notch Reply puts a small robot at the notch; clicking it
drops a terminal down from the screen edge, already running the agent you picked.
When an agent needs approval, the panel opens itself and shows
**Approve** / **Deny** buttons instead of a silent prompt buried in a tab.

Alcove has no extension surface, so nothing can be drawn inside the notch itself.
The robot stands beside it and never covers it.

## Screenshots

| Claude tab — live quota, model and provider | Freebuff tab — its own shell | Plain terminal tab |
| --- | --- | --- |
| ![Claude tab](docs/images/card-claude.png) | ![Freebuff tab](docs/images/card-freebuff.png) | ![Terminal tab](docs/images/card-terminal.png) |

Both images are rendered from the app's own views by `./scripts/shots.sh`; they
are not mockups. The terminal preview shows the tab's working directory and the
command it launches.

## Features

- **One tab per agent, one shell per tab.** Switching tabs is switching terminal
  windows: the other agent keeps its process, scrollback and working directory.
  Nothing is typed into a tab that already has a program running.
- **Agent tabs you choose.** A settings panel turns any agent on or off —
  Freebuff and Claude are on by default, the rest are one click away. With a
  single agent enabled the card shows a single tab.
- **A plain terminal tab.** Enable **Terminal** in settings for a bare login
  shell with no agent in it — somewhere to run a build, a `git` command or a
  one-off script, and expand it to a full window when you need room.
- **A real terminal.** Each tab is a `$SHELL -l` login shell in its own PTY:
  history, tab completion, colours and full-screen TUIs all behave.
- **Approvals in the panel, and in Notification Centre.** `notch ask` blocks a
  script until you click; the card pops, follows the asking agent, and stays up
  while you read. When you are looking elsewhere, a system notification carries
  **Approve** / **Deny** buttons that answer the same question.
- **Live Claude usage.** Session (5-hour) and week (7-day) percentages come from
  the same endpoint Claude Code's `/usage` uses, plus the model and provider that
  served the last request — amber when OmniRoute has failed over.
- **Resizable and expandable.** Drag the grip to widen the card; the arrow turns
  it into a normal window (⌘M, any size) with the same terminals inside.
- **A robot you can place.** Feet at the screen edge, slides down on hover,
  draggable along the top edge, remembered between launches.
- **Menu-bar only.** No Dock icon while idle; ⌃⌥R opens the panel from anywhere.

## Install

### Disk image

Download or build `Notch-Reply-1.6.0.dmg`, open it, and drag **Notch Reply** onto
**Applications**.

The build is signed ad-hoc, not notarized by Apple, so the first launch needs a
right-click → **Open**, or:

```sh
xattr -dr com.apple.quarantine "/Applications/Notch Reply.app"
```

The disk image contains the same note as `Install.txt`.

### From source

```sh
git clone https://github.com/nulltoneaudio/notch-reply.git
cd notch-reply
./scripts/install.sh     # build, install to /Applications, login item, CLI link
```

`./scripts/build-app.sh` only assembles `dist/Notch Reply.app`;
`./scripts/package.sh` produces the distributable DMG, zip and checksums.

## Agents

| Tab | Command typed into its shell | Usage bars |
| --- | --- | --- |
| **Freebuff** | `freebuff` | manual (`notch usage --from freebuff …`) |
| **Claude** | `claude` | live, from Claude Code's account |
| **Copilot** | `copilot` | — |
| **Codex** | `codex` | — |
| **Gemini** | `gemini` | — |
| **Cursor** | `cursor-agent` | — |
| **OpenCode** | `opencode` | — |
| **Terminal** | *(none — plain `$SHELL`)* | — |

Only the tabs enabled in **Settings** appear. Each enabled agent gets
its own shell the first time its tab is shown; disabling one hides the tab but
leaves its process alone. At least one agent always stays enabled.

Open the panel with a click on the robot or **⌃⌥R**; the robot slides down out
of the notch while the card is up and comes back when it closes. Switch tabs by
clicking them or with **⌘⇧]** / **⌘⇧[**. Tab order is yours: the ↑ ↓ buttons
beside each enabled agent in Settings move it, and that order is what the tab bar
shows from then on. The settings panel is the slider button in the card header,
or **Agents…** in the menu-bar menu.

Each agent's shell remembers its own working directory (`shell.cwd.<agent>`), so
Claude can sit in one project while Freebuff sits in another. That also keeps
macOS's folder-permission prompts quiet: an agent started inside one project
does not scan your whole home folder.

## Approvals and status

Everything is plain JSON in `~/.notch-reply/`, written atomically, one file per
agent, so either side can restart without a socket.

A status line from a tab you are not looking at does not take the screen: the
robot rises half out of the notch, bobs four times, then rests half out until
you open the card. An approval still brings the panel up, on the tab that asked,
and a system notification is posted when that tab is not in front.

Because a system notification can be missed — or refused, as macOS does for an
unsigned build — an approval also survives the card: dismiss the panel with a
question still open and a pill under the notch keeps the question on screen with
**Approve** and **Deny**, plus **Open** to go back to the full card. Dismissing
the pill leaves the question in the menu-bar icon and the tab.

```sh
# Ask and block until answered (prints the answer)
notch ask "Publish w_6ea4b3 now?" --options "Yes,Not yet" --timeout 300
notch ask "Ship the release?" --from claude --approve

# Post a status line the card shows
notch say "Harvested w_6ea4b3, 2 listings queued." --from claude

# Inspect or withdraw
notch status --from claude
notch dismiss --from claude
```

`ask` exits 0 with the human's answer on stdout, or 1 on timeout, so it can be
dropped into a hook or a wrapper script. `--from` accepts any agent name above.

### Notifications

When an ask arrives and the card is not already showing that agent's tab, macOS
posts a notification with the question and two actions: **Approve** and **Deny**.
They answer the same `ask`, so the waiting script unblocks either way. Opening the
notification body brings that agent's tab forward instead.

Allow notifications when macOS first asks (System Settings → Notifications →
Notch Reply). To check the wiring, use **Send test notification** in the menu-bar
menu, or from a terminal:

```sh
"/Applications/Notch Reply.app/Contents/MacOS/NotchReply" --probe-notifications
```

The probe prints the authorization status (`0` not determined, `1` denied, `2`
authorized) and posts one banner.

> macOS only delivers notifications from a properly signed app. The default
> `package.sh` build is ad-hoc signed and reports `1` (denied), so banners do not
> appear until the app is signed with a Developer ID. Approvals themselves always
> work in the card, and the menu-bar icon still changes.

## Usage bars

Claude's bars are live. The card reads Claude Code's own credential from the
login keychain and asks the endpoint its `/usage` screen uses
(`api.anthropic.com/api/oauth/usage`), so the session and week percentages and
their reset countdowns are the account's real ones. macOS asks once whether
`security` may read the *Claude Code-credentials* item — choose **Always Allow**.
The token is then cached in `~/.notch-reply/claude-token.json` (mode `0600`) until
shortly before it expires, so rebuilding the app does not raise the dialog again
just because the build has a new signature. While the card is open the numbers
refresh every 90 seconds.

Under the bars, `MODEL · claude-sonnet-5 · VIA CLAUDE` names the model and the
provider OmniRoute used for the most recent request, read from
`~/.omniroute/storage.sqlite`. When a subscription window runs out and OmniRoute
fails over, the line turns amber and names the provider that answered
(`MODEL · … · VIA OPENROUTER — FAILOVER`).

Freebuff and the other agents have no quota API here, so their bars stay manual —
dashes until something pushes real values in:

```sh
notch usage --from freebuff --session 18 --week 44
notch usage --from claude --clear
```

Bars turn amber at 70% and red at 90%.

## CLI

`notch` ships inside the app bundle and is linked onto your PATH by
`install.sh`.

```sh
notch ask "<question>" [--options "Yes,No"] [--approve] [--timeout 300] [--from <agent>]
notch say "<status line>" [--from <agent>]
notch next [--from <agent>] [--wait 300]
notch usage [--from <agent>] [--session N] [--week N] [--clear]
notch status [--from <agent>]
notch dismiss [--from <agent>]

agents: freebuff, claude, copilot, codex, gemini, cursor, opencode
        (default: freebuff)
```

## How it works

- **One window, many terminals.** `AppState` owns a `LocalProcessTerminalView`
  per enabled agent, all parented to the terminal well; only the selected one is
  visible. Starting a shell, launching an agent and resizing are all per agent.
- **SwiftTerm, not an imitation.** Each view is a real PTY; the panel never
  re-implements line editing or TUIs.
- **Files, not sockets.** `~/.notch-reply/` holds `ask-<agent>.json`,
  `say-<agent>.json`, `usage.json` and a debug log, so an agent or the app can
  restart independently.
- **The panel becomes a regular app while open.** A LaunchAgent cannot activate
  itself and a borderless panel cannot become key, so the app switches activation
  policy to take focus, then drops back to a menu-bar agent when it closes.
  `KeyPanel` overrides `canBecomeKey`, and the Edit menu plus a key-equivalent
  fallback make ⌘C/⌘V reach the terminal.

```
Sources/
  NotchReply/      the app (robot, card, tabs, settings, usage, quota)
  NotchShared/     Agent, ask/say/inbox/usage models, file IO
  notch/           the CLI
Packaging/         Info.plist and the install note inside the DMG
scripts/           install, build, package, screenshots
docs/images/       README screenshots
```

## Build, package, verify

```sh
./scripts/install.sh              # build + install + login item + CLI link
./scripts/build-app.sh            # dist/Notch Reply.app only
./scripts/package.sh              # dist/Notch-Reply-1.6.0.dmg, .zip, SHA-256s
./scripts/shots.sh                # regenerate docs/images from the real UI

swift build                       # quick compile check
NotchReply --snapshot /tmp/card.png --agent claude   # layout check, then exit
NotchReply --probe-claude         # print the quota/model inputs and exit
```

For a release other people can open without a Gatekeeper prompt, sign with a
Developer ID and notarize:

```sh
export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
./scripts/package.sh
```

## Limits

- The panel is a popover-style window beside the notch, not inside it: Alcove
  exposes no drawing surface.
- A card that opens itself for an approval cannot take the keyboard; macOS only
  grants activation on real user input. Click into it to type.
- The Claude bars need the keychain item Claude Code writes at login. If access is
  denied or the token has expired, the bars stay dashes and
  `~/.notch-reply/debug.log` says why.
- The model line covers requests OmniRoute served; anything sent straight to
  Anthropic leaves it on the previous route.
- Freebuff usage is only as fresh as the last `notch usage` call.
- Usage bars exist for Claude only; other agents and the plain terminal show
  dashes.
- Rebuilding changes the ad-hoc code signature, so macOS treats it as a new app
  for keychain and folder permissions. The Claude token cache means the keychain
  dialog only returns when the token is close to expiry, but TCC folder prompts
  can reappear after a rebuild. A stable signing identity (a Developer ID, or a
  self-signed code-signing certificate) is what makes permissions stick —
  `CODESIGN_IDENTITY="…" ./scripts/install.sh`. **Always Allow** applies to that
  signature, so it survives rebuilds only when the signature does.
- Notifications need permission, and macOS refuses them outright for ad-hoc
  signed builds. With a Developer ID build they appear; without one, approvals
  stay in the card.
- "Open Freebuff app" brings the desktop app forward but cannot start a
  conversation — the app exposes no prompt entry point.
