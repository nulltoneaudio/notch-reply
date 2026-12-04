import AppKit
import Carbon.HIToolbox
import NotchShared
import SwiftTerm

private let hotKeySignature: OSType = 0x4E52_504C // 'NRPL'

// Robot geometry: a 12x14 sprite at 4pt per pixel. The window keeps its full
// height and slides vertically, so the sprite is drawn anchored to the window's
// bottom — the feet hang at the screen edge and the rest of the body waits just
// above it, out of sight.
private let cell: CGFloat = 4
private let robotWidth: CGFloat = 60
private let robotWindowHeight: CGFloat = 68
private let robotPeek: CGFloat = 22
/// Halfway out of the notch: what the robot shows when something is waiting
/// without being urgent enough to take over the screen.
private let robotHalf: CGFloat = 42
private let robotFull: CGFloat = 68

/// Where the robot sits the first time the app runs: this far left of the
/// screen's mid-x. After that it remembers the x it was dragged to. The card is
/// centred on the robot, so both move together.
private let robotOffset: CGFloat = 190

private let cardWidth: CGFloat = 520
private let cardHeight: CGFloat = 366
private let terminalHeight: CGFloat = 240

/// The card can be widened by dragging the grip under its bottom-right corner.
/// A wider card is a wider terminal: SwiftTerm recomputes the column count, so
/// long command lines and side-by-side panes stop wrapping.
private let minCardWidth: CGFloat = 420
private let maxCardWidth: CGFloat = 1100

private let hotKeyHandler: EventHandlerUPP = { _, _, _ in
    DispatchQueue.main.async { AppState.shared.toggleCard() }
    return noErr
}

// MARK: - palette

private enum Ink {
    static let primary = NSColor(calibratedWhite: 0.96, alpha: 1)
    static let secondary = NSColor(calibratedWhite: 0.68, alpha: 1)
    static let tertiary = NSColor(calibratedWhite: 0.45, alpha: 1)
    static let track = NSColor.white.withAlphaComponent(0.10)
    static let hairline = NSColor.white.withAlphaComponent(0.09)
    static let teal = NSColor(calibratedRed: 0.34, green: 0.89, blue: 0.76, alpha: 1)
    static let amber = NSColor(calibratedRed: 0.91, green: 0.71, blue: 0.29, alpha: 1)
    static let red = NSColor(calibratedRed: 0.90, green: 0.28, blue: 0.36, alpha: 1)
    static let claude = NSColor(calibratedRed: 0.85, green: 0.63, blue: 0.42, alpha: 1)
    static let terminalBackground = NSColor(calibratedWhite: 0.055, alpha: 1)
}

private func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .monospacedDigitSystemFont(ofSize: size, weight: weight)
}

/// A borderless panel refuses key status, which is why the terminal could never
/// take keystrokes. Borderless windows have to opt in explicitly.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// SwiftTerm implements the `paste:` and `copy:` actions, but AppKit only
    /// invokes those from a menu key equivalent. Forward ⌘V/⌘C to the terminal
    /// directly so the clipboard works even when the menu bar is not shown (the
    /// app is a menu-bar agent, so its menu bar never appears).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else { return false }
        let action: Selector
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": action = #selector(NSText.paste(_:))
        case "c": action = #selector(NSText.copy(_:))
        default: return false
        }
        guard let responder = firstResponder, responder.responds(to: action) else { return false }
        NSApp.sendAction(action, to: responder, from: self)
        return true
    }
}

// MARK: - robot

final class RobotView: NSView {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onDragEnd: (() -> Void)?
    var isUnlocked = false

    private var tracking: NSTrackingArea?

    // '.' empty, 'd' dark, 'b' body, 'e' eye, 'a' antenna
    private let sprite: [String] = [
        "....a..a....",
        "....a..a....",
        "...dddddd...",
        "..dbbbbbbd..",
        ".dbbbbbbbbd.",
        ".dbeebbeebd.",
        ".dbbbbbbbbd.",
        ".dbbddddbbd.",
        "..dbbbbbbd..",
        "...dddddd...",
        "..db....bd..",
        "..db....bd..",
        "..db....bd..",
        ".ddd....ddd.",
    ]

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    /// While unlocked a press drags the panel instead of opening the card, so
    /// the robot can be placed without the terminal popping up.
    override func mouseDown(with event: NSEvent) {
        guard isUnlocked, let window else {
            onClick?()
            return
        }
        window.performDrag(with: event)
        onDragEnd?()
    }

    private func color(for pixel: Character) -> NSColor? {
        switch pixel {
        case "d": return NSColor(calibratedWhite: 0.08, alpha: 1)
        case "b": return NSColor(calibratedRed: 0.66, green: 0.72, blue: 0.82, alpha: 1)
        case "e": return NSColor(calibratedRed: 0.24, green: 0.94, blue: 1.0, alpha: 1)
        case "a": return NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.22, alpha: 1)
        default: return nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Anchored to the bottom edge: row 0 (the head) sits highest, the feet
        // sit at the base, so a short window reveals feet only.
        let base: CGFloat = 6
        for (row, pixels) in sprite.enumerated() {
            let y = base + CGFloat(sprite.count - 1 - row) * cell
            for (column, pixel) in pixels.enumerated() {
                guard let color = color(for: pixel) else { continue }
                let rect = NSRect(
                    x: 6 + CGFloat(column) * cell,
                    y: y,
                    width: cell,
                    height: cell
                )
                color.setFill()
                rect.fill()
            }
        }
    }
}

// MARK: - usage bars

final class UsageBar: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    var accent: NSColor = Ink.teal { didSet { needsDisplay = true } }
    var isUnknown = true { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let track = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        Ink.track.setFill()
        track.fill()

        guard !isUnknown else { return }
        let clamped = min(max(fraction, 0), 1)
        guard clamped > 0.001 else { return }
        // Keep the fill at least one bar-height wide so tiny values stay a pill.
        let width = max(bounds.width * CGFloat(clamped), bounds.height)
        let fillRect = NSRect(x: 0, y: 0, width: min(width, bounds.width), height: bounds.height)
        let fill = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
        accent.setFill()
        fill.fill()
    }
}

/// Stand-in for the terminal in a screenshot. SwiftTerm paints into its own
/// layer and keeps its buffer internal, so an offscreen capture of the card
/// cannot include it. This draws the tab's real state instead — the shell's
/// working directory and the command that tab launches — in the same colours
/// and font the live terminal uses.
final class SnapshotTerminalView: NSView {
    var directory: String = "~"
    var command: String = ""

    override func draw(_ dirtyRect: NSRect) {
        Ink.terminalBackground.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()

        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: Ink.primary,
        ]
        let faint: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: Ink.tertiary,
        ]

        let left: CGFloat = 12
        var y = bounds.height - 26
        (directory as NSString).draw(at: NSPoint(x: left, y: y), withAttributes: faint)

        y -= 20
        let prompt = "\u{276F}  \(command)"
        (prompt as NSString).draw(at: NSPoint(x: left, y: y), withAttributes: body)

        // Caret just past the command, like the live prompt.
        let width = (prompt as NSString).size(withAttributes: body).width
        Ink.teal.setFill()
        NSRect(x: left + width + 2, y: y - 1, width: 6, height: 13).fill()
    }
}

/// Bottom-right grip that widens the card. The panel is left-anchored while it
/// is dragged, so the right edge follows the pointer instead of the card
/// growing symmetrically around the robot.
final class ResizeGrip: NSView {
    var onResizeBegin: (() -> Void)?
    var onResize: ((CGFloat) -> Void)?
    var onResizeEnd: (() -> Void)?
    var minWidth: CGFloat = 420
    var maxWidth: CGFloat = 1100

    private var startWidth: CGFloat = 0
    private var startMouseX: CGFloat = 0

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func draw(_ dirtyRect: NSRect) {
        Ink.tertiary.withAlphaComponent(0.9).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        for offset in stride(from: CGFloat(5), through: 13, by: 4) {
            path.move(to: NSPoint(x: bounds.maxX - offset, y: bounds.minY + 4))
            path.line(to: NSPoint(x: bounds.maxX - 4, y: bounds.minY + offset))
        }
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        startWidth = window?.frame.width ?? 0
        startMouseX = NSEvent.mouseLocation.x
        onResizeBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        let width = startWidth + (NSEvent.mouseLocation.x - startMouseX)
        onResize?(min(max(width, minWidth), maxWidth))
    }

    override func mouseUp(with event: NSEvent) {
        onResizeEnd?()
    }
}

// MARK: - app

/// A panel that never takes key status or activation. The pill is a notice: a
/// click on Approve must not pull focus out of the terminal being read.
final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The pill never becomes key, so its buttons have to accept the click that
/// arrives while another window still owns the keyboard.
final class PillButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppState: NSObject, NSApplicationDelegate, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    static let shared = AppState()

    private var robotPanel: NSPanel!
    private var robotView: RobotView!
    private var cardPanel: KeyPanel!
    private var cardContent: NSView!

    private var agentTabs: NSSegmentedControl!
    private var settingsButton: NSButton!
    private var settingsPanel: NSPanel?
    private var agentCheckboxes: [NSButton] = []
    private var captionLabel: NSTextField!
    private var questionLabel: NSTextField!
    private var optionsStack: NSStackView!
    private var topDivider: NSBox!
    private var sessionBar: UsageBar!
    private var weekBar: UsageBar!
    private var sessionLabel: NSTextField!
    private var weekLabel: NSTextField!
    private var sessionValue: NSTextField!
    private var weekValue: NSTextField!
    private var routeLabel: NSTextField!
    private var terminalWell: NSView!
    /// One shell per agent. Switching a tab switches terminals, so a Claude
    /// session and a Freebuff session never share a PTY, scrollback or cwd.
    private var terminals: [Agent: LocalProcessTerminalView] = [:]
    private var closeButton: NSButton!
    private var expandButton: NSButton!
    private var resizeGrip: ResizeGrip!

    private var statusItem: NSStatusItem!
    private var moveMenuItem: NSMenuItem!
    private var expandMenuItem: NSMenuItem!
    private var hotKeyRef: EventHotKeyRef?
    private var pollTimer: Timer?

    private var selected: Agent = .freebuff
    /// Which agents get a tab. Hidden agents keep their shell alive but leave
    /// the tab bar; the set is saved for the app, not per project.
    private var enabledAgents: [Agent] = Agent.defaults
    private var currentAsk: Ask?
    private var cardVisible = false
    /// When the card last came up on purpose. A resign that arrives right after
    /// is the failed activation of that same gesture, not the user leaving.
    private var cardShownAt = Date.distantPast
    /// How much of the sprite shows right now. The card takes the notch line
    /// while it is open, so the robot slides fully out of sight instead of
    /// peeking above the terminal.
    private var robotVisible: CGFloat = robotPeek
    private var robotHovered = false
    private var robotUnlocked = false
    /// Agents with a status line nobody has looked at yet. While this is not
    /// empty the robot half rises and bobs instead of the card taking the screen.
    private var nudgeAgents: Set<Agent> = []
    private var bobUp = false
    private var bobCount = 0
    private var bobTimer: Timer?
    /// The floating approval notice that stands in for a system notification.
    private var pillPanel: PillPanel!
    private var pillCaption: NSTextField!
    private var pillQuestion: NSTextField!
    private var pillApprove: NSButton!
    private var pillDeny: NSButton!
    private var pillAsk: Ask?
    private var pillAgent: Agent?
    private var pillVisible = false
    /// An ask the user waved away from the pill; it stays in the card instead.
    private var pillHiddenFor: String?
    private var lastSay: [Agent: Say] = [:]
    private var lastAskID: [Agent: String] = [:]
    private var lastUsage: UsageBook?
    /// Claude's live quota and the provider/model serving it, both read from
    /// outside the app (Anthropic's usage endpoint, OmniRoute's history).
    private var claudeRoute: ClaudeQuota.Route?
    private var quotaFetchedAt = Date.distantPast
    private var routeCheckedAt = Date.distantPast
    private var quotaInFlight = false
    /// Current card size; the flow layout in `layoutCard()` owns the height and
    /// the resize grip owns the width.
    private var cardHeightNow: CGFloat = cardHeight
    private var cardWidthNow: CGFloat = cardWidth
    /// Left edge held still while the grip is dragged, so widening the card
    /// pushes its right edge instead of its left one.
    private var resizeAnchorLeft: CGFloat?
    private var shellStartedAt: [Agent: Date] = [:]
    private var lastKnownDirectory: [Agent: String] = [:]
    private var launchPending: Set<Agent> = []
    /// The up/down controls that reorder the tab bar, one pair per settings row.
    private var agentMoveButtons: [NSButton] = []

    /// True while rendering README screenshots: skip anything that would touch
    /// the network or raise a keychain prompt.
    private var isSnapshotting = false
    private var snapshotOverlay: SnapshotTerminalView?
    /// True while the card is a regular window instead of the notch popover.
    private var isExpanded = false

    private static let agentDefaultsKey = "agent.selected"
    private static let enabledAgentsKey = "agents.enabled"
    private static let robotXKey = "robot.x"
    private static let robotUnlockedKey = "robot.unlocked"
    private static let cardWidthKey = "card.width"
    private static let shellCwdKey = "shell.cwd"

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotchPaths.ensureDir()
        // Known before the notification centre is touched: a snapshot must not
        // ask for permission or post a banner.
        isSnapshotting = CommandLine.arguments.contains("--snapshot")
            || CommandLine.arguments.contains("--snapshot-hero")
        if CommandLine.arguments.contains("--probe-claude") {
            probeClaude()
            return
        }
        if CommandLine.arguments.contains("--probe-notifications") {
            ApprovalNotifier.shared.probeAndExit()
            return
        }
        if let stored = UserDefaults.standard.stringArray(forKey: Self.enabledAgentsKey) {
            // The stored array is the tab order, not just a set: keep it as
            // written and only drop names this build no longer knows.
            var seen = Set<Agent>()
            let parsed = stored
                .compactMap { Agent(rawName: $0) }
                .filter { seen.insert($0).inserted }
            if !parsed.isEmpty { enabledAgents = parsed }
        }
        selected = Agent(name: UserDefaults.standard.string(forKey: Self.agentDefaultsKey))
        if let override = argument(named: "--agent") {
            selected = Agent(name: override)
            // A screenshot may target an agent that is not switched on yet.
            if !enabledAgents.contains(selected) { enabledAgents.append(selected) }
        }
        if !enabledAgents.contains(selected), let first = enabledAgents.first { selected = first }
        robotUnlocked = UserDefaults.standard.bool(forKey: Self.robotUnlockedKey)
        if let stored = UserDefaults.standard.object(forKey: Self.cardWidthKey) as? Double {
            let limit = min(maxCardWidth, (mainScreen()?.frame.width ?? maxCardWidth) - 24)
            cardWidthNow = min(max(CGFloat(stored), minCardWidth), max(limit, minCardWidth))
        }

        installMainMenu()
        if !isSnapshotting {
            ApprovalNotifier.shared.onAnswer = { [weak self] _ in self?.render() }
            ApprovalNotifier.shared.onOpen = { [weak self] agent in
                guard let self else { return }
                self.select(agent)
                self.showCard(autoLaunch: false)
            }
            ApprovalNotifier.shared.start()
        }
        buildRobot()
        buildCard()
        buildPill()
        buildStatusItem()
        installHotKey()
        startPolling()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // A pending approval stays put: you often click into the terminal to
            // read it before answering. The expanded window behaves like any
            // other window and stays where it is.
            guard let self, !self.isExpanded, self.currentAsk == nil else { return }
            // A show that could not take focus would otherwise be undone by its
            // own resign, dropping the card and popping the robot back up.
            guard Date().timeIntervalSince(self.cardShownAt) > 0.6 else { return }
            self.hideCard()
        }

        NotchIO.log("robot started pid=\(getpid()) selected=\(selected.rawValue)")

        // `--probe-toggle` opens and closes the card once, so the robot's rise
        // and fall can be checked without a hand on the hotkey.
        if CommandLine.arguments.contains("--probe-toggle") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.showCard()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                self?.hideCard()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
                guard let self else { return }
                let visible = Int(self.robotVisible)
                NotchIO.log("probe-toggle cardVisible=\(self.cardVisible) robot=\(visible)")
                NSApp.terminate(nil)
            }
        }

        if let hero = argument(named: "--snapshot-hero") {
            takeHeroSnapshot(to: hero)
        } else if let path = argument(named: "--snapshot") {
            takeSnapshot(to: path)
        }
    }

    /// Opening the app again (Finder, `open -a`, Spotlight) brings the card up
    /// instead of doing nothing, because there is no Dock window to reopen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showCard()
        return false
    }

    /// `NotchReply --probe-claude` prints the Claude row's inputs and exits, so
    /// the keychain → usage endpoint → OmniRoute path can be checked without
    /// opening the card.
    private func probeClaude() {
        ClaudeQuota.fetchQuota { quota in
            let route = ClaudeQuota.readRoute()
            if let quota {
                print("session \(quota.session)% \(quota.sessionReset ?? "")")
                print("week \(quota.week)% \(quota.weekReset ?? "")")
            } else {
                print("session —")
                print("week —")
            }
            if let route {
                print("model \(route.model) provider \(route.provider)")
            } else {
                print("model —")
            }
            exit(quota == nil ? 1 : 0)
        }
    }

    // MARK: snapshot (dev only)

    private func argument(named name: String, fallback: String? = nil) -> String? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: name) else { return nil }
        let next = index + 1
        guard next < args.count, !args[next].hasPrefix("--") else { return fallback }
        return args[next]
    }

    /// `NotchReply --snapshot out.png [--agent claude]` renders the real card —
    /// with a live prompt from that agent's own shell — and exits, so the README
    /// screenshots and layout checks need no screen-recording access.
    private func takeSnapshot(to path: String) {
        prepareSnapshot()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, let image = self.cardImage() else { exit(1) }
            guard let data = image.representation(using: .png, properties: [:]) else { exit(1) }
            do {
                try data.write(to: URL(fileURLWithPath: path))
                FileHandle.standardError.write(Data("snapshot \(path)\n".utf8))
                exit(0)
            } catch {
                exit(1)
            }
        }
    }

    /// `--snapshot-hero out.png` composes the robot and the real card over a
    /// dark desktop for the README hero. Everything drawn comes from the app's
    /// own views, not from a mockup.
    private func takeHeroSnapshot(to path: String) {
        prepareSnapshot()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, let card = self.cardImage() else { exit(1) }
            guard self.renderHero(card: card, to: path) else { exit(1) }
            exit(0)
        }
    }

    private func renderHero(card: NSBitmapImageRep, to path: String) -> Bool {
        let size = NSSize(width: 1400, height: 880)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return false }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context

        let canvas = NSRect(origin: .zero, size: size)
        let gradient = NSGradient(colors: [
            NSColor(calibratedRed: 0.043, green: 0.055, blue: 0.082, alpha: 1),
            NSColor(calibratedRed: 0.094, green: 0.104, blue: 0.141, alpha: 1),
        ])
        gradient?.draw(in: canvas, angle: -90)

        // A soft teal glow behind where the card lands.
        let glow = NSBezierPath(ovalIn: NSRect(x: 300, y: 40, width: 800, height: 640))
        NSColor(calibratedRed: 0.34, green: 0.89, blue: 0.76, alpha: 0.05).setFill()
        glow.fill()

        // Menu bar and notch, so the robot reads as standing at the screen edge.
        NSColor(calibratedWhite: 0.035, alpha: 0.92).setFill()
        NSRect(x: 0, y: size.height - 26, width: size.width, height: 26).fill()
        let notch = NSBezierPath(
            roundedRect: NSRect(x: size.width / 2 - 90, y: size.height - 26, width: 180, height: 28),
            xRadius: 10,
            yRadius: 10
        )
        NSColor.black.setFill()
        notch.fill()

        // Robot at 3x, feet on the menu-bar line.
        let robot = RobotView(frame: NSRect(x: 0, y: 0, width: robotWidth, height: robotWindowHeight))
        robot.wantsLayer = true
        if let robotRep = robot.bitmapImageRepForCachingDisplay(in: robot.bounds) {
            robot.cacheDisplay(in: robot.bounds, to: robotRep)
            let robotImage = NSImage(size: robot.bounds.size)
            robotImage.addRepresentation(robotRep)
            let robotSize = NSSize(width: robotWidth * 3, height: robotWindowHeight * 3)
            robotImage.draw(in: NSRect(
                x: size.width / 2 - robotSize.width / 2,
                y: size.height - 26 - robotSize.height + 22,
                width: robotSize.width,
                height: robotSize.height
            ))
        }

        // The card, centred under the robot with a soft drop shadow.
        let cardSize = NSSize(width: card.size.width, height: card.size.height)
        let cardTop = size.height - 26 - robotWindowHeight * 3 + 2
        let cardRect = NSRect(
            x: size.width / 2 - cardSize.width / 2,
            y: max(48, cardTop - cardSize.height),
            width: cardSize.width,
            height: cardSize.height
        )
        let cardImage = NSImage(size: cardSize)
        cardImage.addRepresentation(card)

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 46
        shadow.shadowOffset = NSSize(width: 0, height: -16)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        cardImage.draw(in: cardRect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            FileHandle.standardError.write(Data("snapshot \(path)\n".utf8))
            return true
        } catch {
            return false
        }
    }

    private func prepareSnapshot() {
        // The visual-effect material does not rasterise outside a live window,
        // so paint the same dark glass the panel shows over the desktop.
        cardContent.wantsLayer = true
        cardContent.layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1).cgColor
        // The route line is normally filled by the first poll, and a snapshot
        // never polls, so read it once here.
        claudeRoute = ClaudeQuota.readRoute()
        render()
        rebuildAgentTabs()
        showCard(autoLaunch: false)
        startShellIfNeeded(selected)

        // The live terminal cannot be captured offscreen, so hide it and draw
        // the tab it would show: same cwd, same command, same colours.
        for view in terminals.values { view.isHidden = true }
        let overlay = SnapshotTerminalView(frame: terminalWell.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.directory = abbreviated(shellStartDirectory(for: selected))
        overlay.command = selected.command
        terminalWell.addSubview(overlay)
        snapshotOverlay = overlay
    }

    private func abbreviated(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + String(path.dropFirst(home.count)) : path
    }

    private func cardImage() -> NSBitmapImageRep? {
        cardContent.layoutSubtreeIfNeeded()
        guard let rep = cardContent.bitmapImageRepForCachingDisplay(in: cardContent.bounds) else { return nil }
        cardContent.cacheDisplay(in: cardContent.bounds, to: rep)
        return rep
    }

    // MARK: robot

    private func buildRobot() {
        let frame = NSRect(
            x: storedRobotLeft(),
            y: topEdge() - robotPeek,
            width: robotWidth,
            height: robotWindowHeight
        )
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = robotUnlocked
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        robotPanel = panel

        robotView = RobotView(frame: NSRect(
            x: 0,
            y: 0,
            width: robotWidth,
            height: robotWindowHeight
        ))
        robotView.onHover = { [weak self] inside in self?.setRobotExpanded(inside) }
        robotView.onClick = { [weak self] in self?.toggleCard() }
        robotView.onDragEnd = { [weak self] in self?.finishRobotDrag() }
        robotView.isUnlocked = robotUnlocked
        panel.contentView = robotView
        panel.orderFrontRegardless()
    }

    private func setRobotExpanded(_ expanded: Bool) {
        robotHovered = expanded
        updateRobotHeight()
    }

    /// Peek at the notch line normally, the whole sprite on hover, and nothing
    /// at all while the card is open — the hotkey pops the card up and the robot
    /// down, then the robot comes back when the card closes. An unlocked robot
    /// stays up so there is always something to grab.
    private func updateRobotHeight() {
        guard robotPanel != nil else { return }
        let target: CGFloat
        if robotUnlocked {
            target = robotFull
        } else if cardVisible {
            target = 0
        } else if robotHovered {
            target = robotFull
        } else if !nudgeAgents.isEmpty {
            // Something is waiting: sit half out and bob, so the notch itself is
            // what tells you, without stealing the keyboard.
            target = bobUp ? robotHalf : robotPeek
        } else {
            target = robotPeek
        }
        guard abs(target - robotVisible) > 0.5 else { return }
        robotVisible = target
        slideRobot(to: target)
        NotchIO.log("robot visible \(Int(target)) of \(Int(robotFull))")
    }

    /// Only the window's y origin changes; the sprite is bottom-anchored, so
    /// lowering the window slides the robot down out of the top edge.
    private func slideRobot(to visible: CGFloat) {
        let frame = NSRect(
            x: robotPanel.frame.origin.x,
            y: topEdge() - visible,
            width: robotWidth,
            height: robotWindowHeight
        )
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            robotPanel.animator().setFrame(frame, display: true)
        }
    }

    // MARK: card

    private func buildCard() {
        let frame = cardFrame()
        // Borderless windows refuse key status unless the subclass opts in —
        // without that the terminal could never be typed into.
        let panel = KeyPanel(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self
        cardPanel = panel

        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            NotchIO.log("card became key")
            guard let self else { return }
            self.render()
            self.cardPanel.makeFirstResponder(self.terminal)
            self.refreshTerminal()
        }

        // NSGlassEffectView draws nothing inside a borderless transparent
        // panel, so the card uses the popover material system panels use.
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantDark)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 26
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        effect.autoresizingMask = [.width, .height]
        panel.contentView = effect
        let content = effect
        cardContent = content

        // header: one tab per enabled agent — terminal-window tabs, not a
        // picker — plus settings and dismiss. A single agent still shows a tab.
        agentTabs = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: self, action: #selector(agentTabChanged))
        agentTabs.segmentStyle = .rounded
        agentTabs.controlSize = .small
        agentTabs.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        agentTabs.selectedSegment = 0
        content.addSubview(agentTabs)

        settingsButton = NSButton(
            image: NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Agent settings")!,
            target: self,
            action: #selector(openSettings)
        )
        settingsButton.isBordered = false
        settingsButton.contentTintColor = .tertiaryLabelColor
        settingsButton.toolTip = "Choose which agents get a tab"
        content.addSubview(settingsButton)

        closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Dismiss")!,
            target: self,
            action: #selector(closeClicked)
        )
        closeButton.isBordered = false
        closeButton.contentTintColor = .tertiaryLabelColor
        closeButton.frame = NSRect(x: cardWidth - 38, y: cardHeight - 41, width: 20, height: 20)
        content.addSubview(closeButton)

        expandButton = NSButton(
            image: NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Expand terminal")!,
            target: self,
            action: #selector(toggleExpanded)
        )
        expandButton.isBordered = false
        expandButton.contentTintColor = .tertiaryLabelColor
        expandButton.frame = NSRect(x: cardWidth - 62, y: cardHeight - 41, width: 20, height: 20)
        content.addSubview(expandButton)

        // approval / status line
        captionLabel = monoLabel(size: 9, weight: .bold, color: Ink.tertiary)
        captionLabel.maximumNumberOfLines = 1
        captionLabel.lineBreakMode = .byTruncatingTail
        captionLabel.frame = NSRect(x: 16, y: cardHeight - 82, width: cardWidth - 32, height: 12)
        content.addSubview(captionLabel)

        questionLabel = NSTextField(labelWithString: "")
        questionLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        questionLabel.textColor = Ink.primary
        questionLabel.maximumNumberOfLines = 2
        questionLabel.lineBreakMode = .byWordWrapping
        questionLabel.cell?.wraps = true
        questionLabel.cell?.isScrollable = false
        questionLabel.frame = NSRect(x: 16, y: cardHeight - 124, width: cardWidth - 32, height: 34)
        content.addSubview(questionLabel)

        optionsStack = NSStackView(frame: NSRect(x: 16, y: cardHeight - 158, width: cardWidth - 32, height: 26))
        optionsStack.orientation = .horizontal
        optionsStack.spacing = 8
        content.addSubview(optionsStack)

        topDivider = divider(at: 0)
        content.addSubview(topDivider)

        // usage: two compact columns
        let columnWidth = (cardWidth - 32 - 12) / 2
        let rightX = 16 + columnWidth + 12

        sessionLabel = monoLabel(size: 9, weight: .medium, color: Ink.tertiary)
        sessionLabel.frame = NSRect(x: 16, y: cardHeight - 192, width: 110, height: 12)
        content.addSubview(sessionLabel)

        sessionValue = monoLabel(size: 11, weight: .medium, color: Ink.secondary)
        sessionValue.alignment = .right
        sessionValue.frame = NSRect(x: 16 + columnWidth - 60, y: cardHeight - 193, width: 60, height: 13)
        content.addSubview(sessionValue)

        weekLabel = monoLabel(size: 9, weight: .medium, color: Ink.tertiary)
        weekLabel.frame = NSRect(x: rightX, y: cardHeight - 192, width: 110, height: 12)
        content.addSubview(weekLabel)

        weekValue = monoLabel(size: 11, weight: .medium, color: Ink.secondary)
        weekValue.alignment = .right
        weekValue.frame = NSRect(x: rightX + columnWidth - 60, y: cardHeight - 193, width: 60, height: 13)
        content.addSubview(weekValue)

        sessionBar = UsageBar(frame: NSRect(x: 16, y: cardHeight - 210, width: columnWidth, height: 6))
        content.addSubview(sessionBar)

        weekBar = UsageBar(frame: NSRect(x: rightX, y: cardHeight - 210, width: columnWidth, height: 6))
        content.addSubview(weekBar)

        // Which model the agent is actually pulling, and through which
        // provider — amber once OmniRoute has failed over off the subscription.
        routeLabel = monoLabel(size: 9, weight: .medium, color: Ink.tertiary)
        routeLabel.maximumNumberOfLines = 1
        routeLabel.lineBreakMode = .byTruncatingTail
        routeLabel.frame = NSRect(x: 16, y: cardHeight - 228, width: cardWidth - 32, height: 11)
        content.addSubview(routeLabel)

        // a real shell: line editing, history and completion come from the
        // shell itself, not from us
        terminalWell = NSView(frame: NSRect(x: 14, y: 14, width: cardWidth - 28, height: terminalHeight))
        terminalWell.wantsLayer = true
        // Backs the terminal while its own render layer warms up, so the well is
        // never a white rectangle for a frame.
        terminalWell.layer?.backgroundColor = Ink.terminalBackground.cgColor
        terminalWell.layer?.cornerRadius = 10
        terminalWell.layer?.masksToBounds = true
        terminalWell.layer?.borderWidth = 0.5
        terminalWell.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        terminalWell.autoresizingMask = [.width, .height]
        content.addSubview(terminalWell)

        // The selected agent's terminal is built here; the rest are added by
        // `terminal(for:)` when their tab first appears.

        // A grip rather than a resizable style mask: a borderless panel has no
        // title bar for AppKit to hang edge-resizing on.
        resizeGrip = ResizeGrip(frame: NSRect(x: cardWidthNow - 58, y: 2, width: 22, height: 12))
        resizeGrip.minWidth = minCardWidth
        resizeGrip.maxWidth = maxCardWidth
        resizeGrip.toolTip = "Drag to widen the panel"
        resizeGrip.onResizeBegin = { [weak self] in
            guard let self else { return }
            self.resizeAnchorLeft = self.cardPanel.frame.minX
        }
        resizeGrip.onResize = { [weak self] width in
            self?.setCardWidth(width)
        }
        resizeGrip.onResizeEnd = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(Double(self.cardWidthNow), forKey: Self.cardWidthKey)
            NotchIO.log("card width \(Int(self.cardWidthNow))")
        }
        content.addSubview(resizeGrip)

        for agent in enabledAgents { _ = terminal(for: agent) }
        rebuildAgentTabs()
        layoutCard()
        showTerminal(for: selected)
    }

    /// Everything hangs off one vertical cursor, so the card can lose the
    /// approval banner (or the status line) without leaving a hole behind.
    private func layoutCard() {
        let hasCaption = !captionLabel.stringValue.isEmpty
        let hasAsk = currentAsk != nil
        // The route line only exists for Claude: Freebuff does not run through
        // OmniRoute, so there would be nothing true to put there.
        let hasRoute = selected == .claude

        var height: CGFloat = 16 + 26 + 8
        if hasCaption { height += 12 + 6 }
        if hasAsk { height += 34 + 8 + 26 + 10 }
        height += 14 + 14
        height += 22 + 12
        if hasRoute { height += 15 }
        height += terminalHeight
        height += 14

        // Expanded, the window owns its size and the terminal simply fills the
        // space left under the header.
        if isExpanded {
            cardHeightNow = cardContent.bounds.height
        } else if abs(height - cardHeightNow) > 0.5 || abs(cardWidthNow - cardPanel.frame.width) > 0.5 {
            cardHeightNow = height
            let frame = cardFrame()
            cardPanel.setFrame(frame, display: false)
            cardContent.frame = NSRect(origin: .zero, size: frame.size)
        }

        let width = isExpanded ? cardContent.bounds.width : cardWidthNow
        var cursor = (isExpanded ? cardContent.bounds.height : cardHeightNow) - 16

        cursor -= 26
        let headerWidth = max(width - 14 - 96 - 8, 110)
        agentTabs.frame = NSRect(x: 14, y: cursor + 1, width: headerWidth, height: 24)
        let segmentWidth = max(52, min(96, headerWidth / CGFloat(max(enabledAgents.count, 1))))
        for index in 0..<max(agentTabs.segmentCount, 0) {
            agentTabs.setWidth(segmentWidth, forSegment: index)
        }
        settingsButton.frame = NSRect(x: width - 86, y: cursor + 3, width: 20, height: 20)
        closeButton.frame = NSRect(x: width - 38, y: cursor + 3, width: 20, height: 20)
        closeButton.isHidden = isExpanded
        expandButton.frame = NSRect(x: width - 62, y: cursor + 3, width: 20, height: 20)
        cursor -= 8

        if hasCaption {
            cursor -= 12
            captionLabel.frame = NSRect(x: 16, y: cursor, width: width - 32, height: 12)
            cursor -= 6
        }

        if hasAsk {
            cursor -= 34
            questionLabel.frame = NSRect(x: 16, y: cursor, width: width - 32, height: 34)
            cursor -= 8
            cursor -= 26
            optionsStack.frame = NSRect(x: 16, y: cursor, width: width - 32, height: 26)
            cursor -= 10
        }

        cursor -= 14
        topDivider.frame = NSRect(x: 18, y: cursor, width: width - 36, height: 1)
        cursor -= 14

        let columnWidth = (width - 32 - 12) / 2
        let rightX = 16 + columnWidth + 12

        sessionLabel.frame = NSRect(x: 16, y: cursor - 12, width: 110, height: 12)
        sessionValue.frame = NSRect(x: 16 + columnWidth - 60, y: cursor - 13, width: 60, height: 13)
        weekLabel.frame = NSRect(x: rightX, y: cursor - 12, width: 110, height: 12)
        weekValue.frame = NSRect(x: rightX + columnWidth - 60, y: cursor - 13, width: 60, height: 13)
        sessionBar.frame = NSRect(x: 16, y: cursor - 22, width: columnWidth, height: 6)
        weekBar.frame = NSRect(x: rightX, y: cursor - 22, width: columnWidth, height: 6)
        cursor -= 22
        if hasRoute {
            cursor -= 12
            routeLabel.frame = NSRect(x: 16, y: cursor, width: width - 32, height: 11)
            cursor -= 3
        }
        cursor -= 12

        terminalWell.frame = NSRect(x: 14, y: 14, width: width - 28, height: max(cursor - 14, 40))
        resizeGrip.frame = NSRect(x: width - 58, y: 2, width: 22, height: 12)
        resizeGrip.isHidden = isExpanded
    }

    /// Widening the card widens the terminal well, and SwiftTerm turns that into
    /// more columns for the shell. The font size never changes.
    private func setCardWidth(_ width: CGFloat) {
        let limit = min(maxCardWidth, (mainScreen()?.frame.width ?? maxCardWidth) - 24)
        let clamped = min(max(width, minCardWidth), max(limit, minCardWidth))
        guard abs(clamped - cardWidthNow) > 0.5 else { return }
        cardWidthNow = clamped
        layoutCard()
    }

    private func divider(at y: CGFloat) -> NSBox {
        let box = NSBox(frame: NSRect(x: 18, y: y, width: cardWidth - 36, height: 1))
        box.boxType = .separator
        return box
    }

    private func monoLabel(size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = mono(size, weight)
        label.textColor = color
        return label
    }

    /// AppKit turns ⌘V into a `paste:` action only through a menu key
    /// equivalent, and this app had no main menu at all — so nothing ever asked
    /// the terminal to paste, even though SwiftTerm implements `paste:` and
    /// `copy:`. The menu bar is not drawn while the app is a menu-bar agent, but
    /// its equivalents still reach the responder chain of the card's window.
    private func installMainMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit

        let mainMenu = NSMenu()
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "text.bubble",
            accessibilityDescription: "Freebuff"
        )
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Notch Reply…  ⌃⌥R", action: #selector(openFromMenu), keyEquivalent: ""))
        expandMenuItem = NSMenuItem(title: "Expand terminal", action: #selector(toggleExpanded), keyEquivalent: "")
        menu.addItem(expandMenuItem)
        menu.addItem(NSMenuItem(title: "Agents…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Send test notification", action: #selector(testNotification), keyEquivalent: ""))
        let nextAgentItem = NSMenuItem(title: "Next agent", action: #selector(nextAgent), keyEquivalent: "]")
        nextAgentItem.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(nextAgentItem)
        let previousAgentItem = NSMenuItem(title: "Previous agent", action: #selector(previousAgent), keyEquivalent: "[")
        previousAgentItem.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(previousAgentItem)
        menu.addItem(NSMenuItem(title: "Open Freebuff app", action: #selector(openFreebuff), keyEquivalent: ""))
        menu.addItem(.separator())

        moveMenuItem = NSMenuItem(title: "", action: #selector(toggleRobotLock), keyEquivalent: "")
        menu.addItem(moveMenuItem)
        menu.addItem(NSMenuItem(title: "Reset robot position", action: #selector(resetRobotPosition), keyEquivalent: ""))
        menu.addItem(.separator())

        // The grip is small by nature; these make the width reachable without
        // aiming at a corner.
        menu.addItem(NSMenuItem(title: "Wider panel", action: #selector(widerPanel), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Narrower panel", action: #selector(narrowerPanel), keyEquivalent: ""))
        menu.addItem(.separator())

        // The agent runs inside this app's process tree, so macOS attributes its
        // folder access to Notch Reply and asks for each protected folder.
        menu.addItem(NSMenuItem(title: "Privacy settings (Full Disk Access)…", action: #selector(openPrivacySettings), keyEquivalent: ""))
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items { item.target = self }
        updateMoveMenuItem()
        updateExpandMenuItem()
        statusItem.menu = menu
    }

    private func installHotKey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &eventType, nil, nil)

        let hotKeyID = EventHotKeyID(signature: hotKeySignature, id: 1)
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_R),
            UInt32(controlKey | optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        NotchIO.log("hotkey ⌃⌥R status=\(status)")
    }

    // MARK: geometry

    private func mainScreen() -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    private func topEdge() -> CGFloat { mainScreen()?.frame.maxY ?? 0 }
    private func screenMidX() -> CGFloat { mainScreen()?.frame.midX ?? 0 }

    // MARK: robot position

    /// Saved drag position, or the default spot left of the notch.
    private func storedRobotLeft() -> CGFloat {
        if let stored = UserDefaults.standard.object(forKey: Self.robotXKey) as? Double {
            return CGFloat(stored)
        }
        return screenMidX() - robotOffset
    }

    private func robotLeft() -> CGFloat { robotPanel?.frame.origin.x ?? storedRobotLeft() }

    /// Horizontal only: the robot keeps its feet on the notch line.
    private func setRobotLeft(_ left: CGFloat) {
        UserDefaults.standard.set(Double(left), forKey: Self.robotXKey)
        // Moving the robot re-centres the card on it, dropping any left edge the
        // resize grip was holding.
        resizeAnchorLeft = nil
        let visible = robotVisible
        robotPanel.setFrame(
            NSRect(x: left, y: topEdge() - visible, width: robotWidth, height: robotWindowHeight),
            display: true
        )
        if cardVisible { cardPanel.setFrame(cardFrame(), display: true) }
    }

    private func finishRobotDrag() {
        var left = robotPanel.frame.origin.x
        if let screen = mainScreen() {
            left = min(max(left, screen.frame.minX + 8), screen.frame.maxX - robotWidth - 8)
        }
        setRobotLeft(left)
        NotchIO.log("robot moved x=\(Int(left)) unlocked=\(robotUnlocked)")
    }

    private func cardFrame() -> NSRect {
        var x = resizeAnchorLeft ?? (robotLeft() + robotWidth / 2 - cardWidthNow / 2)
        if let screen = mainScreen() {
            x = min(max(x, screen.frame.minX + 12), screen.frame.maxX - cardWidthNow - 12)
        }
        // The robot leaves a gap the card would otherwise float under, so the
        // clearance follows whatever is actually showing: full robot when it
        // peeks above the card, one peek's worth when it is out of the way.
        let clearance = max(robotVisible, robotFull / 2)
        let y = topEdge() - clearance - cardHeightNow - 8
        return NSRect(x: x, y: y, width: cardWidthNow, height: cardHeightNow)
    }

    // MARK: card state

    private func render() {
        currentAsk = NotchIO.readAsk(selected)
        let say = lastSay[selected] ?? NotchIO.readSay(selected)
        if let say { lastSay[selected] = say }

        if let ask = currentAsk {
            captionLabel.stringValue = "\(selected.tag) REQUESTS APPROVAL"
            captionLabel.textColor = selected == .claude ? Ink.claude : Ink.teal
            questionLabel.stringValue = ask.text
        } else {
            captionLabel.stringValue = say?.text ?? ""
            captionLabel.textColor = Ink.secondary
            questionLabel.stringValue = ""
        }

        for view in optionsStack.arrangedSubviews {
            optionsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if let ask = currentAsk {
            let options = (ask.options?.isEmpty == false) ? ask.options! : ["Approve", "Deny"]
            for (index, option) in options.enumerated() {
                let button = NSButton(title: option, target: self, action: #selector(answerClicked(_:)))
                button.bezelStyle = .push
                button.controlSize = .small
                button.font = NSFont.systemFont(ofSize: 11, weight: .medium)
                if index == 0 {
                    button.bezelColor = selected == .claude ? Ink.claude : Ink.teal
                }
                optionsStack.addArrangedSubview(button)
            }
        }
        optionsStack.isHidden = optionsStack.arrangedSubviews.isEmpty

        routeLabel.stringValue = routeText()
        routeLabel.textColor = claudeRoute.map { $0.provider == "claude" ? Ink.tertiary : Ink.amber } ?? Ink.tertiary

        let book = NotchIO.readUsageBook()
        lastUsage = book
        apply(usage: book.usage(for: selected))

        layoutCard()

        updateStatusIcon()
        updatePill()
    }

    // MARK: approval pill

    private func buildPill() {
        let size = NSSize(width: 380, height: 86)
        let panel = PillPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        pillCaption = monoLabel(size: 9, weight: .bold, color: Ink.teal)
        pillCaption.frame = NSRect(x: 16, y: 58, width: 280, height: 12)
        effect.addSubview(pillCaption)

        pillQuestion = NSTextField(wrappingLabelWithString: "")
        pillQuestion.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        pillQuestion.textColor = Ink.primary
        pillQuestion.maximumNumberOfLines = 2
        pillQuestion.frame = NSRect(x: 16, y: 30, width: 300, height: 30)
        effect.addSubview(pillQuestion)

        let close = PillButton(
            image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss")!,
            target: self,
            action: #selector(pillDismissClicked)
        )
        close.isBordered = false
        close.imagePosition = .imageOnly
        close.contentTintColor = Ink.tertiary
        close.frame = NSRect(x: size.width - 30, y: size.height - 28, width: 18, height: 18)
        effect.addSubview(close)

        let open = PillButton(title: "Open", target: self, action: #selector(pillOpenClicked))
        open.bezelStyle = .push
        open.controlSize = .small
        open.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        open.frame = NSRect(x: 16, y: 8, width: 62, height: 24)
        effect.addSubview(open)

        pillDeny = PillButton(title: "Deny", target: self, action: #selector(pillDenyClicked))
        pillDeny.bezelStyle = .push
        pillDeny.controlSize = .small
        pillDeny.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        pillDeny.frame = NSRect(x: size.width - 190, y: 8, width: 78, height: 24)
        effect.addSubview(pillDeny)

        pillApprove = PillButton(title: "Approve", target: self, action: #selector(pillApproveClicked))
        pillApprove.bezelStyle = .push
        pillApprove.controlSize = .small
        pillApprove.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        pillApprove.frame = NSRect(x: size.width - 106, y: 8, width: 90, height: 24)
        effect.addSubview(pillApprove)

        pillPanel = panel
    }

    /// The question is shown by whichever enabled tab is waiting; the selected
    /// tab wins when more than one is.
    private func pendingAsk() -> (agent: Agent, ask: Ask)? {
        if enabledAgents.contains(selected), let ask = NotchIO.readAsk(selected) {
            return (selected, ask)
        }
        for agent in enabledAgents where agent != selected {
            if let ask = NotchIO.readAsk(agent) { return (agent, ask) }
        }
        return nil
    }

    /// Keeps the pill in step with the card: hidden while the card is on screen,
    /// visible whenever an approval is waiting with the card down.
    private func updatePill() {
        guard pillPanel != nil else { return }
        guard !cardVisible, !isSnapshotting,
              let pending = pendingAsk(),
              pending.ask.id != pillHiddenFor else {
            hidePill()
            return
        }
        pillAgent = pending.agent
        pillAsk = pending.ask
        pillCaption.stringValue = "\(pending.agent.tag) REQUESTS APPROVAL"
        pillCaption.textColor = pending.agent == .claude ? Ink.claude : Ink.teal
        pillQuestion.stringValue = pending.ask.text
        let options = (pending.ask.options?.isEmpty == false) ? pending.ask.options! : ["Approve", "Deny"]
        pillApprove.title = options.first ?? "Approve"
        pillDeny.title = options.count > 1 ? options[1] : "Deny"
        showPill()
    }

    private func pillFrame() -> NSRect {
        let size = NSSize(width: 380, height: 86)
        let midX = mainScreen()?.frame.midX ?? screenMidX()
        // Just under the menu bar, centred on the notch rather than on the robot:
        // the robot is off to one side and this is about the screen edge.
        return NSRect(x: midX - size.width / 2, y: topEdge() - 44 - size.height,
                      width: size.width, height: size.height)
    }

    private func showPill() {
        guard !pillVisible else { return }
        pillVisible = true
        pillPanel.setFrame(pillFrame(), display: true)
        pillPanel.alphaValue = 0
        pillPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            pillPanel.animator().alphaValue = 1
        }
        NotchIO.log("pill shown for \(pillAgent?.rawValue ?? "?")")
    }

    private func hidePill() {
        guard pillVisible, pillPanel != nil else { return }
        pillVisible = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            pillPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.pillVisible else { return }
            self.pillPanel.orderOut(nil)
        })
    }

    @objc private func pillApproveClicked() { pillAnswer(with: pillApprove.title) }
    @objc private func pillDenyClicked() { pillAnswer(with: pillDeny.title) }

    @objc private func pillDismissClicked() {
        // Waved away here, still waiting in the card and the menu-bar icon.
        pillHiddenFor = pillAsk?.id
        hidePill()
        NotchIO.log("pill dismissed for \(pillAsk?.id ?? "-")")
    }

    @objc private func pillOpenClicked() {
        guard let agent = pillAgent else { return }
        select(agent)
        showCard(autoLaunch: false)
    }

    private func pillAnswer(with text: String) {
        guard let ask = pillAsk, let agent = pillAgent else { return }
        answer(ask, agent: agent, text: text)
        updatePill()
    }

    /// "MODEL · claude-sonnet-5 · VIA CLAUDE", or the fallback provider in
    /// amber when OmniRoute answered from somewhere else.
    private func routeText() -> String {
        guard selected == .claude, let route = claudeRoute else { return "" }
        let via = route.provider == "claude" ? "VIA CLAUDE" : "VIA \(route.provider.uppercased()) — FAILOVER"
        return "MODEL · \(route.model) · \(via)"
    }

    /// Reads the subscription windows and the serving route. Both live outside
    /// the app, so each is throttled: the endpoint every 90s (it is the same
    /// call Claude's /usage makes), the local history every 15s so a failover
    /// shows up quickly.
    private func refreshClaude() {
        // A screenshot must not block on a keychain prompt or a network call.
        guard !isSnapshotting, selected == .claude, cardVisible else { return }

        let now = Date()
        if now.timeIntervalSince(routeCheckedAt) > 15 {
            routeCheckedAt = now
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let route = ClaudeQuota.readRoute()
                DispatchQueue.main.async {
                    guard let self, route != self.claudeRoute else { return }
                    self.claudeRoute = route
                    if self.cardVisible { self.render() }
                }
            }
        }

        guard now.timeIntervalSince(quotaFetchedAt) > 90, !quotaInFlight else { return }
        quotaInFlight = true
        quotaFetchedAt = now
        ClaudeQuota.fetchQuota { [weak self] quota in
            DispatchQueue.main.async {
                guard let self else { return }
                self.quotaInFlight = false
                guard let quota else { return }
                // The bars read the shared usage file, so pushing the numbers
                // there keeps `notch usage --from claude` honest too.
                var book = NotchIO.readUsageBook()
                book.set(
                    Usage(
                        session: quota.session,
                        week: quota.week,
                        sessionReset: quota.sessionReset,
                        weekReset: quota.weekReset
                    ),
                    for: .claude
                )
                NotchIO.writeUsageBook(book)
                if self.cardVisible { self.render() }
            }
        }
    }

    private func apply(usage: Usage?) {
        guard let usage else {
            sessionLabel.stringValue = "SESSION"
            weekLabel.stringValue = "WEEK"
            sessionValue.stringValue = "—"
            weekValue.stringValue = "—"
            sessionBar.isUnknown = true
            weekBar.isUnknown = true
            sessionBar.fraction = 0
            weekBar.fraction = 0
            return
        }

        sessionLabel.stringValue = usage.sessionReset.map { "SESSION · \($0.uppercased())" } ?? "SESSION"
        weekLabel.stringValue = usage.weekReset.map { "WEEK · \($0.uppercased())" } ?? "WEEK"

        sessionValue.stringValue = "\(Int(usage.session.rounded()))%"
        weekValue.stringValue = "\(Int(usage.week.rounded()))%"

        sessionValue.textColor = tint(for: usage.session)
        weekValue.textColor = tint(for: usage.week)

        sessionBar.isUnknown = false
        weekBar.isUnknown = false
        sessionBar.accent = tint(for: usage.session)
        weekBar.accent = tint(for: usage.week)
        sessionBar.fraction = usage.session / 100
        weekBar.fraction = usage.week / 100
    }

    private func tint(for percent: Double) -> NSColor {
        if percent >= 90 { return Ink.red }
        if percent >= 70 { return Ink.amber }
        return Ink.teal
    }

    private func updateStatusIcon() {
        let pending = Agent.allCases.contains { NotchIO.readAsk($0) != nil }
        statusItem.button?.image = NSImage(
            systemSymbolName: pending ? "text.bubble.fill" : "text.bubble",
            accessibilityDescription: pending ? "Approval waiting" : "Notch Reply"
        )
    }

    // MARK: show / hide

    /// `autoLaunch` is false when the card opens itself for an approval: the
    /// banner is the thing to look at, not a fresh agent session.
    private func showCard(autoLaunch: Bool = true) {
        // Marked visible before rendering: a render with the card still "down"
        // would flash the approval pill for a frame before the card covers it.
        let opening = !cardVisible
        cardVisible = true
        cardShownAt = Date()
        render()
        // The card is the bigger version of the same question.
        updatePill()
        // The card owns the notch line from here, so the robot is already out of
        // the way when the frame is measured and the card sits under the notch.
        updateRobotHeight()
        nudgeAgents.removeAll()
        stopBobIfNeeded()
        if opening {
            let target = cardFrame()
            cardPanel.setFrame(target, display: false)
            cardPanel.alphaValue = 0
            var start = target
            start.origin.y += 6
            cardPanel.setFrame(start, display: false)
            cardPanel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                cardPanel.animator().alphaValue = 1
                cardPanel.animator().setFrame(target, display: false)
            }
        }
        // A background agent is only granted activation when a user gesture
        // starts it (click on the robot, ⌃⌥R). Becoming a regular app for the
        // duration is what makes that request stick.
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        cardPanel.makeKeyAndOrderFront(nil)
        cardPanel.makeKey()
        startShellIfNeeded(selected)
        cardPanel.makeFirstResponder(terminal)
        refreshTerminal()
        refreshClaude()
        if autoLaunch { launchAgent(selected) }

        // The first request can be dropped if it races the app launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.cardVisible, !self.cardPanel.isKeyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.cardPanel.makeKey()
            self.cardPanel.makeFirstResponder(self.terminal)
            self.refreshTerminal()
        }

        // The shell paints its first prompt a moment after it starts, while the
        // card is still animating in; repaint once it has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.cardVisible else { return }
            self.refreshTerminal()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            let keyAtShow = self.cardPanel.isKeyWindow
            let responder = self.cardPanel.firstResponder is TerminalView ? "terminal" : "other"
            let policy = NSApp.activationPolicy().rawValue
            let active = NSApp.isActive
            let canKey = self.cardPanel.canBecomeKey
            let frame = self.cardPanel.frame
            // The system only grants activation on real user input, so a card
            // that popped on its own can come up unfocused. Say so instead of
            // showing a terminal that silently swallows keystrokes.
            NotchIO.log(
                "card key atShow=\(keyAtShow) responder=\(responder) policy=\(policy) "
                + "active=\(active) canKey=\(canKey) frame=\(frame)"
            )
        }
    }

    private func hideCard() {
        // An expanded card is a real window: closing it folds it back into the
        // notch rather than leaving a big hidden window behind.
        if isExpanded { collapseCard(); return }
        guard cardVisible else { return }
        cardVisible = false
        cardPanel.resignKey()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            cardPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.cardVisible else { return }
            self.cardPanel.orderOut(nil)
            self.updateRobotHeight()
            // A question still waiting after the card is dismissed belongs in
            // the pill: nothing else on screen would show it.
            self.updatePill()
            // No Dock icon lingers once the card is gone. The policy has to stay
            // regular while visible or the app deactivates and the terminal
            // loses the keyboard.
            NSApp.setActivationPolicy(.accessory)
        })
    }

    // MARK: shell

    /// Each agent starts its own login shell, in its own PTY, the first time its
    /// tab is shown. Nothing is shared, so `freebuff` in one tab and `claude` in
    /// another never type into the same process.
    private func startShellIfNeeded(_ agent: Agent) {
        guard shellStartedAt[agent] == nil else { return }
        shellStartedAt[agent] = Date()
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let directory = shellStartDirectory(for: agent)
        terminal(for: agent).startProcess(
            executable: shell,
            args: ["-l"],
            environment: nil,
            execName: nil,
            currentDirectory: directory
        )
        NotchIO.log("shell started \(shell) for \(agent.rawValue) in \(directory)")
    }

    /// Where that agent's shell starts: the directory it was last left in. Kept
    /// per agent, so Claude can sit in one project while Freebuff sits in
    /// another. Claude indexing the whole home folder is what made macOS ask for
    /// Downloads, Photos and the rest; one project folder keeps that quiet.
    private func shellStartDirectory(for agent: Agent) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let remembered = UserDefaults.standard.string(forKey: Self.shellCwdKey + "." + agent.rawValue)
            ?? UserDefaults.standard.string(forKey: Self.shellCwdKey)
        guard let remembered, FileManager.default.fileExists(atPath: remembered) else { return home }
        return remembered
    }

    /// A shell's live working directory, read from the kernel rather than from
    /// prompt hooks, so it works with any shell setup.
    private func shellDirectory(for agent: Agent) -> String? {
        guard let view = terminals[agent], let pid = view.process?.shellPid, pid > 0 else { return nil }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw -> String in
            guard let base = raw.baseAddress else { return "" }
            return String(cString: base.assumingMemoryBound(to: CChar.self))
        }
        return path.isEmpty ? nil : path
    }

    private func rememberShellDirectory() {
        for agent in shellStartedAt.keys {
            guard let directory = shellDirectory(for: agent),
                  directory != lastKnownDirectory[agent] else { continue }
            lastKnownDirectory[agent] = directory
            UserDefaults.standard.set(directory, forKey: Self.shellCwdKey + "." + agent.rawValue)
        }
    }

    /// True when something other than the login shell owns the terminal: a
    /// running agent TUI, an editor, a long command.
    private func shellBusy(_ agent: Agent) -> Bool { childCount(agent) > 0 }

    private func childCount(_ agent: Agent) -> Int {
        guard let view = terminals[agent], let pid = view.process?.shellPid, pid > 0 else { return 0 }
        var children = [pid_t](repeating: 0, count: 32)
        let found = children.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return 0 }
            return proc_listchildpids(pid, base, Int32(buffer.count * MemoryLayout<pid_t>.size))
        }
        return max(Int(found), 0)
    }

    /// SwiftTerm only paints a surface it considers dirty, and it suspends its
    /// render loop while the card is ordered out, so the prompt the shell wrote
    /// before the card appeared would stay invisible until something resized
    /// the view. Re-running the size change invalidates the whole surface.
    private func refreshTerminal() {
        guard terminals[selected] != nil else { return }
        let view = terminal
        view.setFrameSize(view.frame.size)
        view.needsDisplay = true
    }

    /// Only the selected agent's terminal is visible; the rest keep their screen
    /// contents in their own buffers, so switching back is instant.
    private func showTerminal(for agent: Agent) {
        // Showing a tab means its shell exists. A plain shell tab has no agent
        // command to run, and typing into a view with no process goes nowhere,
        // which is what made the Terminal tab come up blank.
        startShellIfNeeded(agent)
        for (name, view) in terminals { view.isHidden = name != agent }
        let view = terminal(for: agent)
        view.frame = NSRect(origin: .zero, size: terminalWell.bounds.size)
        view.isHidden = false
        if cardVisible { cardPanel.makeFirstResponder(view) }
        refreshTerminal()
    }

    /// The terminal that belongs to an agent, created on first use.
    @discardableResult
    private func terminal(for agent: Agent) -> LocalProcessTerminalView {
        if let existing = terminals[agent] { return existing }
        let view = LocalProcessTerminalView(frame: NSRect(origin: .zero, size: terminalWell.bounds.size))
        view.processDelegate = self
        view.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        view.nativeBackgroundColor = Ink.terminalBackground
        view.nativeForegroundColor = Ink.primary
        view.caretColor = Ink.teal
        view.autoresizingMask = [.width, .height]
        // SwiftTerm stops painting while its window is ordered out; keep the
        // surface live so a hidden tab still has its scrollback when it returns.
        view.suspendsRenderingWhenNotVisible = false
        view.isHidden = agent != selected
        terminalWell.addSubview(view)
        terminals[agent] = view
        return view
    }

    private var terminal: LocalProcessTerminalView { terminal(for: selected) }

    // MARK: terminal delegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        NotchIO.log("terminal size \(newCols)x\(newRows)")
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        statusItem.button?.toolTip = title.isEmpty ? "Notch Reply" : title
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}


    func processTerminated(source: TerminalView, exitCode: Int32?) {
        let agent = terminals.first { $0.value === source }?.key
        if let agent {
            shellStartedAt[agent] = nil
            lastKnownDirectory[agent] = nil
        }
        NotchIO.log("shell exited \(agent?.rawValue ?? "?") \(exitCode.map(String.init) ?? "signal")")
    }

    // MARK: actions

    func toggleCard() {
        if isExpanded { collapseCard(); return }
        if cardVisible { hideCard() } else { showCard() }
    }

    // MARK: expand / collapse

    @objc private func toggleExpanded() {
        if isExpanded { collapseCard() } else { expandCard() }
    }

    /// Turns the notch popover into a regular resizable window with the same
    /// terminal in it — the shell, its scrollback and a running agent all come
    /// along, because only the window changes, not the process.
    private func expandCard() {
        guard !isExpanded else { return }
        if !cardVisible { showCard(autoLaunch: false) }
        isExpanded = true

        cardPanel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        cardPanel.title = "Notch Reply — \(selected.displayName)"
        cardPanel.titleVisibility = .visible
        cardPanel.level = .normal
        cardPanel.collectionBehavior = [.fullScreenPrimary]
        cardPanel.isMovable = true
        cardPanel.animationBehavior = .documentWindow
        cardContent.layer?.cornerRadius = 0
        closeButton.isHidden = true
        resizeGrip.isHidden = true
        expandButton.image = NSImage(
            systemSymbolName: "arrow.down.right.and.arrow.up.left",
            accessibilityDescription: "Collapse terminal"
        )
        expandButton.toolTip = "Collapse back into the notch"
        updateExpandMenuItem()

        if let visible = (mainScreen() ?? NSScreen.main)?.visibleFrame {
            let width = min(1100, visible.width - 120)
            let height = min(820, visible.height - 120)
            cardPanel.setFrame(
                NSRect(
                    x: visible.midX - width / 2,
                    y: visible.midY - height / 2,
                    width: width,
                    height: height
                ),
                display: true,
                animate: true
            )
        }

        layoutCard()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        cardPanel.makeKeyAndOrderFront(nil)
        cardPanel.makeKey()
        cardPanel.makeFirstResponder(terminal)
        refreshTerminal()
        NotchIO.log("card expanded to window")
    }

    /// Folds the window back into the notch popover, keeping the shell alive.
    private func collapseCard() {
        guard isExpanded else { return }
        isExpanded = false

        cardPanel.styleMask = [.borderless]
        cardPanel.titleVisibility = .hidden
        cardPanel.level = .statusBar
        cardPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        cardPanel.isMovable = false
        cardPanel.animationBehavior = .none
        cardContent.layer?.cornerRadius = 26
        closeButton.isHidden = false
        resizeGrip.isHidden = false
        expandButton.image = NSImage(
            systemSymbolName: "arrow.up.left.and.arrow.down.right",
            accessibilityDescription: "Expand terminal"
        )
        expandButton.toolTip = "Expand to a window"
        updateExpandMenuItem()

        // The panel is still window-sized, so force the compact geometry back.
        cardHeightNow = 0
        layoutCard()
        cardVisible = true
        cardPanel.makeKeyAndOrderFront(nil)
        cardPanel.makeKey()
        cardPanel.makeFirstResponder(terminal)
        refreshTerminal()
        NotchIO.log("card collapsed to notch")
    }

    private func updateExpandMenuItem() {
        expandMenuItem?.title = isExpanded ? "Collapse terminal" : "Expand terminal"
        expandMenuItem?.state = isExpanded ? .on : .off
    }

    // MARK: window delegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard isExpanded, sender === cardPanel else { return true }
        // The red button folds the window back into the notch instead of
        // tearing the terminal down.
        collapseCard()
        return false
    }

    func windowDidResize(_ notification: Notification) {
        guard isExpanded, (notification.object as? NSWindow) === cardPanel else { return }
        layoutCard()
    }

    @objc private func openFromMenu() { showCard() }
    @objc private func closeClicked() { hideCard() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleRobotLock() {
        robotUnlocked.toggle()
        UserDefaults.standard.set(robotUnlocked, forKey: Self.robotUnlockedKey)
        robotView.isUnlocked = robotUnlocked
        robotPanel.isMovable = robotUnlocked
        updateMoveMenuItem()
        setRobotExpanded(robotUnlocked)
        NotchIO.log("robot unlocked=\(robotUnlocked)")
    }

    private func updateMoveMenuItem() {
        moveMenuItem?.title = robotUnlocked ? "Lock robot position" : "Move robot…"
        moveMenuItem?.state = robotUnlocked ? .on : .off
    }

    @objc private func testNotification() {
        ApprovalNotifier.shared.postTest()
        NotchIO.log("test notification requested from the menu")
    }

    @objc private func openPrivacySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        NSWorkspace.shared.open(url)
    }

    @objc private func widerPanel() { adjustCardWidth(120) }
    @objc private func narrowerPanel() { adjustCardWidth(-120) }

    private func adjustCardWidth(_ delta: CGFloat) {
        setCardWidth(cardWidthNow + delta)
        UserDefaults.standard.set(Double(cardWidthNow), forKey: Self.cardWidthKey)
        NotchIO.log("card width \(Int(cardWidthNow)) (menu)")
    }

    @objc private func resetRobotPosition() {
        let left = screenMidX() - robotOffset
        resizeAnchorLeft = nil
        setRobotLeft(left)
        NotchIO.log("robot reset x=\(Int(left))")
    }

    @objc private func agentTabChanged() {
        let index = agentTabs.selectedSegment
        guard index >= 0, index < enabledAgents.count else { return }
        switchTo(enabledAgents[index])
    }

    /// Switching tabs is switching terminals: the agent keeps its shell, its
    /// scrollback and whatever TUI is running in it.
    private func switchTo(_ agent: Agent) {
        guard enabledAgents.contains(agent) else { return }
        if agent == selected {
            if cardVisible { launchAgent(agent) }
            return
        }
        selected = agent
        UserDefaults.standard.set(agent.rawValue, forKey: Self.agentDefaultsKey)
        agentTabs.selectedSegment = enabledAgents.firstIndex(of: agent) ?? 0
        if isExpanded { cardPanel.title = "Notch Reply — \(agent.displayName)" }
        // Looking at a tab is what the nudge was asking for.
        nudgeAgents.remove(agent)
        stopBobIfNeeded()
        showTerminal(for: agent)
        render()
        launchAgent(agent)
        NotchIO.log("agent -> \(agent.rawValue)")
    }

    /// Brings an agent's own interface up in its own terminal — once. If its
    /// shell is idle the command is typed there; if a TUI or a command already
    /// owns that PTY nothing is typed, because the bytes would land in that
    /// program's input instead.
    private func launchAgent(_ agent: Agent) {
        guard cardVisible, enabledAgents.contains(agent) else { return }
        // Every tab gets a shell; only agents get a command typed into it.
        startShellIfNeeded(agent)
        guard agent.launchesAgent else { return }
        guard !launchPending.contains(agent) else { return }

        // A shell that is still starting has no foreground program of its own,
        // so the busy check would block the very launch it is there to protect.
        let shellAge = Date().timeIntervalSince(shellStartedAt[agent] ?? .distantPast)
        if shellAge > 1.5, shellBusy(agent) {
            NotchIO.log("terminal busy for \(agent.rawValue), not starting \(agent.command)")
            return
        }

        launchPending.insert(agent)
        let baseline = childCount(agent)
        attemptLaunch(agent, attempt: 0, baseline: baseline, startedAt: Date())
    }

    /// Types the agent's command and checks whether it actually started.
    ///
    /// A login shell is not reading its PTY for the first moments after it is
    /// spawned, and a write that lands too early is dropped — which is why a
    /// fresh tab used to need a fixed wait. Instead, try again on a short
    /// schedule and stop as soon as a child process appears, so a fast machine
    /// launches in a few hundred milliseconds and a slow shell still gets there.
    private func attemptLaunch(_ agent: Agent, attempt: Int, baseline: Int, startedAt: Date) {
        // A short tail: a first run can sit behind a macOS permission dialog (a
        // rebuilt ad-hoc signature asks for the Claude keychain item again), and
        // the command should still land after it is dismissed. Kept to four tries
        // so an agent that is not installed does not fill the tab with
        // "command not found" lines.
        let delays: [Double] = [0.2, 0.6, 1.4, 3.0]
        guard attempt < delays.count else {
            launchPending.remove(agent)
            let ms = Int(Date().timeIntervalSince(startedAt) * 1000)
            NotchIO.log("gave up launching \(agent.command) in \(agent.rawValue) after \(ms)ms")
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt]) { [weak self] in
            guard let self, self.launchPending.contains(agent), self.cardVisible else { return }

            if attempt > 0, self.childCount(agent) > baseline {
                self.launchPending.remove(agent)
                let ms = Int(Date().timeIntervalSince(startedAt) * 1000)
                NotchIO.log("\(agent.command) running in \(agent.rawValue) after \(ms)ms")
                if agent == self.selected, let view = self.terminals[agent] {
                    self.cardPanel.makeFirstResponder(view)
                }
                return
            }

            guard let view = self.terminals[agent] else { return }
            // Ctrl-U drops a half-typed line first, so the command is never
            // spliced onto whatever was already at the prompt.
            view.send(txt: "\u{15}\(agent.command)\r")
            self.attemptLaunch(agent, attempt: attempt + 1, baseline: baseline, startedAt: startedAt)
        }
    }

    private func select(_ agent: Agent) {
        // A question from a hidden agent is announced by the menu-bar icon, not
        // by a tab the user asked not to see.
        guard enabledAgents.contains(agent) else {
            NotchIO.log("ask from hidden agent \(agent.rawValue)")
            return
        }
        guard agent != selected else { return }
        selected = agent
        UserDefaults.standard.set(agent.rawValue, forKey: Self.agentDefaultsKey)
        agentTabs.selectedSegment = enabledAgents.firstIndex(of: agent) ?? 0
        showTerminal(for: agent)
        NotchIO.log("agent -> \(agent.rawValue) (auto)")
    }

    // MARK: agents / settings

    /// Rebuilds the tab bar from the enabled set. Called at launch and whenever
    /// the settings panel changes what is on.
    private func rebuildAgentTabs() {
        guard agentTabs != nil else { return }
        if !enabledAgents.contains(selected), let first = enabledAgents.first {
            selected = first
            UserDefaults.standard.set(first.rawValue, forKey: Self.agentDefaultsKey)
        }
        agentTabs.segmentCount = enabledAgents.count
        for (index, agent) in enabledAgents.enumerated() {
            agentTabs.setLabel(agent.tag, forSegment: index)
        }
        agentTabs.selectedSegment = enabledAgents.firstIndex(of: selected) ?? 0
        layoutCard()
        NotchIO.log("tabs: \(enabledAgents.map(\.rawValue).joined(separator: ","))")
    }

    @objc private func nextAgent() { stepAgent(1) }
    @objc private func previousAgent() { stepAgent(-1) }

    private func stepAgent(_ delta: Int) {
        guard enabledAgents.count > 1 else { return }
        let current = enabledAgents.firstIndex(of: selected) ?? 0
        let next = (current + delta + enabledAgents.count) % enabledAgents.count
        switchTo(enabledAgents[next])
    }

    @objc private func openSettings() {
        if settingsPanel == nil { buildSettingsPanel() }
        guard let panel = settingsPanel else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NotchIO.log("settings opened")
    }

    private func buildSettingsPanel() {
        let rowHeight: CGFloat = 46
        let height = 160 + rowHeight * CGFloat(Agent.allCases.count)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Notch Reply — Agents"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.appearance = NSAppearance(named: .vibrantDark)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 470, height: height))
        panel.contentView = content

        let title = monoLabel(size: 10, weight: .bold, color: Ink.secondary)
        title.stringValue = "AGENT TABS"
        title.frame = NSRect(x: 22, y: height - 44, width: 200, height: 14)
        content.addSubview(title)

        let note = NSTextField(wrappingLabelWithString: "Each enabled agent gets its own tab and its own shell. Hidden agents keep running but leave the tab bar.")
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = Ink.tertiary
        note.frame = NSRect(x: 22, y: height - 84, width: 426, height: 32)
        content.addSubview(note)

        agentCheckboxes = []
        for (index, agent) in Agent.allCases.enumerated() {
            let y = height - 118 - CGFloat(index) * rowHeight
            let box = NSButton(
                checkboxWithTitle: "  \(agent.displayName)",
                target: self,
                action: #selector(agentToggled(_:))
            )
            box.tag = index
            box.state = enabledAgents.contains(agent) ? .on : .off
            box.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            box.frame = NSRect(x: 22, y: y, width: 220, height: 20)
            content.addSubview(box)
            agentCheckboxes.append(box)

            let hint = monoLabel(size: 10, weight: .regular, color: Ink.tertiary)
            hint.stringValue = agent.launchesAgent ? agent.command : "$SHELL"
            hint.frame = NSRect(x: 46, y: y - 17, width: 240, height: 13)
            content.addSubview(hint)

            let up = moveButton(symbol: "chevron.up", up: true, row: index)
            up.frame = NSRect(x: 300, y: y, width: 22, height: 18)
            content.addSubview(up)
            agentMoveButtons.append(up)

            let down = moveButton(symbol: "chevron.down", up: false, row: index)
            down.frame = NSRect(x: 324, y: y, width: 22, height: 18)
            content.addSubview(down)
            agentMoveButtons.append(down)
        }
        refreshSettingsRows()

        let footer = NSTextField(labelWithString: "⌘⇧] / ⌘⇧[ switches tabs. ↑ ↓ reorder them; at least one stays on.")
        footer.font = NSFont.systemFont(ofSize: 10.5)
        footer.textColor = Ink.tertiary
        footer.frame = NSRect(x: 22, y: 16, width: 426, height: 14)
        content.addSubview(footer)

        panel.delegate = self
        settingsPanel = panel

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            guard let self, !self.cardVisible, !self.isExpanded else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func moveButton(symbol: String, up: Bool, row: Int) -> NSButton {
        let button = NSButton(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: up ? "Move tab left" : "Move tab right")!,
            target: self,
            action: up ? #selector(moveAgentUp(_:)) : #selector(moveAgentDown(_:))
        )
        button.tag = row
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = Ink.tertiary
        button.toolTip = up ? "Move this tab left" : "Move this tab right"
        return button
    }

    @objc private func agentToggled(_ sender: NSButton) {
        let index = sender.tag
        guard index >= 0, index < Agent.allCases.count else { return }
        let agent = Agent.allCases[index]

        var next = enabledAgents
        if sender.state == .on {
            if !next.contains(agent) { next.append(agent) }
        } else {
            // A card with no tabs would have nowhere to type.
            guard next.count > 1 else {
                sender.state = .on
                NSSound.beep()
                NotchIO.log("refused to hide the last agent")
                return
            }
            next.removeAll { $0 == agent }
        }

        // Appending rather than re-sorting keeps the order the user set: a
        // newly enabled agent lands at the end of the tab bar.
        enabledAgents = next
        UserDefaults.standard.set(enabledAgents.map(\.rawValue), forKey: Self.enabledAgentsKey)
        if !enabledAgents.contains(selected), let first = enabledAgents.first {
            selected = first
            UserDefaults.standard.set(first.rawValue, forKey: Self.agentDefaultsKey)
            showTerminal(for: first)
        }
        rebuildAgentTabs()
        refreshSettingsRows()
        render()
        NotchIO.log("agents enabled: \(enabledAgents.map(\.rawValue).joined(separator: ","))")
    }

    @objc private func moveAgentUp(_ sender: NSButton) { moveAgent(row: sender.tag, by: -1) }
    @objc private func moveAgentDown(_ sender: NSButton) { moveAgent(row: sender.tag, by: 1) }

    /// The settings rows list every agent, but the order that matters is the
    /// tab bar, so a move only applies to an agent that is switched on.
    private func moveAgent(row: Int, by delta: Int) {
        guard row >= 0, row < Agent.allCases.count else { return }
        let agent = Agent.allCases[row]
        guard let from = enabledAgents.firstIndex(of: agent) else { return }
        let to = from + delta
        guard enabledAgents.indices.contains(to) else { return }
        enabledAgents.swapAt(from, to)
        UserDefaults.standard.set(enabledAgents.map(\.rawValue), forKey: Self.enabledAgentsKey)
        rebuildAgentTabs()
        refreshSettingsRows()
        NotchIO.log("tab order: \(enabledAgents.map(\.rawValue).joined(separator: ","))")
    }

    /// Reflects the live tab order back into the panel: checkbox states, and a
    /// move button only usable where it would actually move something.
    private func refreshSettingsRows() {
        for (index, agent) in Agent.allCases.enumerated() {
            guard index < agentCheckboxes.count else { continue }
            agentCheckboxes[index].state = enabledAgents.contains(agent) ? .on : .off
            let up = index * 2
            let down = up + 1
            guard agentMoveButtons.indices.contains(down) else { continue }
            let position = enabledAgents.firstIndex(of: agent)
            agentMoveButtons[up].isEnabled = position.map { $0 > 0 } ?? false
            agentMoveButtons[down].isEnabled = position.map { $0 < enabledAgents.count - 1 } ?? false
        }
    }

    @objc private func openFreebuff() {
        let url = URL(fileURLWithPath: "/Applications/Freebuff.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NotchIO.log("open Freebuff failed: \(error.localizedDescription)") }
        }
    }

    /// The banner's buttons are the agent's own options, or Approve/Deny when
    /// it just asked for a yes.
    @objc private func answerClicked(_ sender: NSButton) {
        guard let ask = currentAsk else { return }
        answer(ask, agent: selected, text: sender.title)
    }

    /// One answer path for the card and the pill: the reply is written once, the
    /// ask file goes away, and any stale banner for it can no longer answer it.
    private func answer(_ ask: Ask, agent: Agent, text: String) {
        NotchIO.write(Reply(id: ask.id, text: text, source: agent), to: NotchPaths.replyFile)
        try? FileManager.default.removeItem(at: NotchPaths.askFile(agent))
        NotchIO.log("approval \(agent.rawValue) \(ask.id): \(text)")
        lastAskID[agent] = nil
        if agent == selected { currentAsk = nil }
        render()
        if cardVisible { cardPanel.makeFirstResponder(terminal) }
    }

    // MARK: polling

    private func startBobIfNeeded() {
        guard bobTimer == nil, !nudgeAgents.isEmpty else { return }
        bobCount = 0
        bobTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard !self.nudgeAgents.isEmpty, !self.cardVisible else {
                self.stopBobIfNeeded()
                return
            }
            // A few bobs, then it rests half out until someone looks: a waiting
            // robot should be noticeable, not a metronome.
            if self.bobCount >= 8 {
                self.bobTimer?.invalidate()
                self.bobTimer = nil
                self.bobUp = true
                self.updateRobotHeight()
                return
            }
            self.bobCount += 1
            self.bobUp.toggle()
            self.updateRobotHeight()
        }
        NotchIO.log("robot nudging for \(nudgeAgents.map(\.rawValue).joined(separator: ","))")
    }

    private func stopBobIfNeeded() {
        guard bobTimer != nil || bobUp else { return }
        bobTimer?.invalidate()
        bobTimer = nil
        bobUp = false
        bobCount = 0
        updateRobotHeight()
    }

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        if !shellStartedAt.isEmpty { rememberShellDirectory() }
        var eventAgent: Agent?
        var statusAgent: Agent?

        for agent in Agent.allCases {
            if let say = NotchIO.readSay(agent) {
                // Keyed on the timestamp as well as the text: an agent that
                // finishes twice with the same line is still two events.
                if say.text != lastSay[agent]?.text || say.ts != lastSay[agent]?.ts {
                    lastSay[agent] = say
                    // Ignore stale feed lines from before this launch.
                    if say.ts > launchTime { statusAgent = statusAgent ?? agent }
                }
            } else {
                nudgeAgents.remove(agent)
            }

            if let ask = NotchIO.readAsk(agent), ask.id != lastAskID[agent] {
                lastAskID[agent] = ask.id
                // No banner for a question that is already on screen.
                let looking = cardVisible && selected == agent && NSApp.isActive
                ApprovalNotifier.shared.post(ask: ask, agent: agent, banner: !looking)
                eventAgent = eventAgent ?? agent
            } else if NotchIO.readAsk(agent) == nil {
                lastAskID[agent] = nil
            }
        }

        // A status line is worth a glance, not the keyboard: if that tab is not
        // already in front, raise the robot and let the card stay down.
        if let statusAgent, !(cardVisible && selected == statusAgent && NSApp.isActive) {
            nudgeAgents.insert(statusAgent)
            startBobIfNeeded()
        }
        if nudgeAgents.isEmpty { stopBobIfNeeded() }

        if let eventAgent {
            select(eventAgent)
            if cardVisible { render() } else { showCard(autoLaunch: false) }
            return
        }

        if cardVisible {
            let book = NotchIO.readUsageBook()
            if book != lastUsage { render() }
            refreshClaude()
        }
    }
}

private let launchTime = Date().timeIntervalSince1970

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = AppState.shared
app.run()
