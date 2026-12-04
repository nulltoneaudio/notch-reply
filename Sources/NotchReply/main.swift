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

private extension Agent {
    /// What has to be typed into the card's shell to bring this agent's own
    /// interface up.
    var launchCommand: String {
        switch self {
        case .freebuff: return "freebuff"
        case .claude: return "claude"
        }
    }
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

final class AppState: NSObject, NSApplicationDelegate, NSWindowDelegate, LocalProcessTerminalViewDelegate {
    static let shared = AppState()

    private var robotPanel: NSPanel!
    private var robotView: RobotView!
    private var cardPanel: KeyPanel!
    private var cardContent: NSView!

    private var agentPopUp: NSPopUpButton!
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
    private var terminalWell: NSView!
    private var terminal: LocalProcessTerminalView!
    private var closeButton: NSButton!
    private var expandButton: NSButton!
    private var resizeGrip: ResizeGrip!

    private var statusItem: NSStatusItem!
    private var moveMenuItem: NSMenuItem!
    private var expandMenuItem: NSMenuItem!
    private var hotKeyRef: EventHotKeyRef?
    private var pollTimer: Timer?

    private var selected: Agent = .freebuff
    private var currentAsk: Ask?
    private var cardVisible = false
    private var robotExpanded = false
    private var robotUnlocked = false
    private var shellStarted = false
    private var lastSay: [Agent: Say] = [:]
    private var lastAskID: [Agent: String] = [:]
    private var lastUsage: UsageBook?
    /// Current card size; the flow layout in `layoutCard()` owns the height and
    /// the resize grip owns the width.
    private var cardHeightNow: CGFloat = cardHeight
    private var cardWidthNow: CGFloat = cardWidth
    /// Left edge held still while the grip is dragged, so widening the card
    /// pushes its right edge instead of its left one.
    private var resizeAnchorLeft: CGFloat?
    private var shellStartedAt = Date.distantPast
    private var lastKnownDirectory: String?
    private var launchPending = false
    /// True while the card is a regular window instead of the notch popover.
    private var isExpanded = false

    private static let agentDefaultsKey = "agent.selected"
    private static let robotXKey = "robot.x"
    private static let robotUnlockedKey = "robot.unlocked"
    private static let cardWidthKey = "card.width"
    private static let shellCwdKey = "shell.cwd"

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotchPaths.ensureDir()
        selected = Agent(name: UserDefaults.standard.string(forKey: Self.agentDefaultsKey))
        if let override = argument(named: "--agent") { selected = Agent(name: override) }
        robotUnlocked = UserDefaults.standard.bool(forKey: Self.robotUnlockedKey)
        if let stored = UserDefaults.standard.object(forKey: Self.cardWidthKey) as? Double {
            let limit = min(maxCardWidth, (mainScreen()?.frame.width ?? maxCardWidth) - 24)
            cardWidthNow = min(max(CGFloat(stored), minCardWidth), max(limit, minCardWidth))
        }

        installMainMenu()
        buildRobot()
        buildCard()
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
            self.hideCard()
        }

        NotchIO.log("robot started pid=\(getpid()) selected=\(selected.rawValue)")

        if let path = snapshotPath() { takeSnapshot(to: path) }
    }

    // MARK: snapshot (dev only)

    /// `NotchReply --snapshot /tmp/card.png [--agent claude]` renders the card
    /// offscreen and exits, so the layout can be checked without screen-recording
    /// access.
    private func snapshotPath() -> String? {
        argument(named: "--snapshot", fallback: "/tmp/notch-card.png")
    }

    private func argument(named name: String, fallback: String? = nil) -> String? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: name) else { return nil }
        let next = index + 1
        guard next < args.count, !args[next].hasPrefix("--") else { return fallback }
        return args[next]
    }

    private func takeSnapshot(to path: String) {
        // The visual-effect material does not rasterise outside a live window,
        // so paint the same dark glass the panel shows over the desktop.
        cardContent.wantsLayer = true
        cardContent.layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1).cgColor
        render()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { exit(1) }
            let view = self.cardContent!
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
            do {
                try data.write(to: URL(fileURLWithPath: path))
                FileHandle.standardError.write(Data("snapshot \(path)\n".utf8))
                exit(0)
            } catch {
                exit(1)
            }
        }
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
        // While it is unlocked the whole robot stays up, so there is always
        // something to grab.
        let wanted = expanded || robotUnlocked
        guard wanted != robotExpanded else { return }
        robotExpanded = wanted
        slideRobot(to: wanted ? robotFull : robotPeek)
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

        // header: agent picker + dismiss
        agentPopUp = NSPopUpButton(frame: NSRect(x: 14, y: cardHeight - 44, width: 150, height: 26), pullsDown: false)
        agentPopUp.bezelStyle = .inline
        agentPopUp.controlSize = .small
        agentPopUp.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        agentPopUp.contentTintColor = .white
        agentPopUp.addItems(withTitles: Agent.allCases.map { $0.tag })
        agentPopUp.selectItem(at: Agent.allCases.firstIndex(of: selected) ?? 0)
        agentPopUp.target = self
        agentPopUp.action = #selector(agentChanged)
        content.addSubview(agentPopUp)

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

        terminal = LocalProcessTerminalView(frame: NSRect(origin: .zero, size: terminalWell.bounds.size))
        terminal.processDelegate = self
        terminal.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        terminal.nativeBackgroundColor = Ink.terminalBackground
        terminal.nativeForegroundColor = Ink.primary
        terminal.caretColor = Ink.teal
        terminal.autoresizingMask = [.width, .height]
        // SwiftTerm stops painting while its window is ordered out, and a card
        // that opens with a prompt already written came up blank until the next
        // resize. Keep the surface live instead of relying on that first frame.
        terminal.suspendsRenderingWhenNotVisible = false
        terminalWell.addSubview(terminal)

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

        layoutCard()
    }

    /// Everything hangs off one vertical cursor, so the card can lose the
    /// approval banner (or the status line) without leaving a hole behind.
    private func layoutCard() {
        let hasCaption = !captionLabel.stringValue.isEmpty
        let hasAsk = currentAsk != nil

        var height: CGFloat = 16 + 26 + 8
        if hasCaption { height += 12 + 6 }
        if hasAsk { height += 34 + 8 + 26 + 10 }
        height += 14 + 14
        height += 22 + 12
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
        agentPopUp.frame = NSRect(x: 14, y: cursor, width: 150, height: 26)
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
        let visible = robotExpanded ? robotFull : robotPeek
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
        let y = topEdge() - robotFull - cardHeightNow - 8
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

        let book = NotchIO.readUsageBook()
        lastUsage = book
        apply(usage: book.usage(for: selected))

        layoutCard()

        updateStatusIcon()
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
        render()
        if !cardVisible {
            cardVisible = true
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
        startShellIfNeeded()
        cardPanel.makeFirstResponder(terminal)
        refreshTerminal()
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
            // No Dock icon lingers once the card is gone. The policy has to stay
            // regular while visible or the app deactivates and the terminal
            // loses the keyboard.
            NSApp.setActivationPolicy(.accessory)
        })
    }

    // MARK: shell

    private func startShellIfNeeded() {
        guard !shellStarted else { return }
        shellStarted = true
        shellStartedAt = Date()
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        terminal.startProcess(
            executable: shell,
            args: ["-l"],
            environment: nil,
            execName: nil,
            currentDirectory: shellStartDirectory()
        )
        NotchIO.log("shell started \(shell) in \(shellStartDirectory())")
    }

    /// Where the card's shell starts: the directory it was last left in. Claude
    /// indexing the whole home folder is what made macOS ask for Downloads,
    /// Photos and the rest; starting in the project you were last in keeps it
    /// to one folder.
    private func shellStartDirectory() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let remembered = UserDefaults.standard.string(forKey: Self.shellCwdKey),
              FileManager.default.fileExists(atPath: remembered) else { return home }
        return remembered
    }

    /// The shell's live working directory, read from the kernel rather than from
    /// prompt hooks, so it works with any shell setup.
    private func shellDirectory() -> String? {
        guard let pid = terminal?.process?.shellPid, pid > 0 else { return nil }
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
        guard let directory = shellDirectory(), directory != lastKnownDirectory else { return }
        lastKnownDirectory = directory
        UserDefaults.standard.set(directory, forKey: Self.shellCwdKey)
    }

    /// True when something other than the login shell owns the terminal: a
    /// running agent TUI, an editor, a long command.
    private var shellBusy: Bool {
        guard let pid = terminal?.process?.shellPid, pid > 0 else { return false }
        var children = [pid_t](repeating: 0, count: 32)
        let found = children.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return 0 }
            return proc_listchildpids(pid, base, Int32(buffer.count * MemoryLayout<pid_t>.size))
        }
        return found > 0
    }

    /// SwiftTerm only paints a surface it considers dirty, and it suspends its
    /// render loop while the card is ordered out, so the prompt the shell wrote
    /// before the card appeared would stay invisible until something resized
    /// the view. Re-running the size change invalidates the whole surface.
    private func refreshTerminal() {
        guard let view = terminal else { return }
        view.setFrameSize(view.frame.size)
        view.needsDisplay = true
    }

    // MARK: terminal delegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        NotchIO.log("terminal size \(newCols)x\(newRows)")
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        statusItem.button?.toolTip = title.isEmpty ? "Notch Reply" : title
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        shellStarted = false
        NotchIO.log("shell exited \(exitCode.map(String.init) ?? "signal")")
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

    @objc private func agentChanged() {
        let index = agentPopUp.indexOfSelectedItem
        guard index >= 0, index < Agent.allCases.count else { return }
        selected = Agent.allCases[index]
        UserDefaults.standard.set(selected.rawValue, forKey: Self.agentDefaultsKey)
        NotchIO.log("agent -> \(selected.rawValue)")
        if isExpanded { cardPanel.title = "Notch Reply — \(selected.displayName)" }
        render()
        launchAgent(selected)
    }

    /// Picking an agent types its command into the card's shell, so the panel
    /// comes up with that interface already running instead of at a bare prompt.
    private func launchAgent(_ agent: Agent) {
        guard cardVisible else { return }
        // Typing only reaches the shell when the shell owns the terminal. With
        // an agent TUI (or vim, or a running command) in the foreground those
        // bytes land in that program's input instead — which is how picking an
        // agent a second time turned into stray prompts and permission dialogs.
        guard !shellBusy else {
            NotchIO.log("terminal busy, not starting \(agent.launchCommand)")
            return
        }
        // A second pick before the first keystrokes land would queue a second
        // `claude` behind them, and that one would be typed into Claude.
        guard !launchPending else { return }
        launchPending = true
        startShellIfNeeded()
        // A freshly spawned shell needs a beat before its PTY accepts input.
        let fresh = Date().timeIntervalSince(shellStartedAt) < 0.6
        DispatchQueue.main.asyncAfter(deadline: .now() + (fresh ? 0.45 : 0)) { [weak self] in
            guard let self else { return }
            self.launchPending = false
            guard self.cardVisible else { return }
            // Ctrl-U drops a half-typed line first, so the command is never
            // spliced onto whatever was already at the prompt.
            self.terminal.send(txt: "\u{15}\(agent.launchCommand)\r")
            self.cardPanel.makeFirstResponder(self.terminal)
            NotchIO.log("launched \(agent.launchCommand) in the card terminal")
        }
    }

    private func select(_ agent: Agent) {
        guard agent != selected else { return }
        selected = agent
        UserDefaults.standard.set(agent.rawValue, forKey: Self.agentDefaultsKey)
        agentPopUp.selectItem(at: Agent.allCases.firstIndex(of: agent) ?? 0)
        NotchIO.log("agent -> \(agent.rawValue) (auto)")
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
        NotchIO.write(Reply(id: ask.id, text: sender.title, source: selected), to: NotchPaths.replyFile)
        try? FileManager.default.removeItem(at: NotchPaths.askFile(selected))
        NotchIO.log("approval \(selected.rawValue) \(ask.id): \(sender.title)")
        currentAsk = nil
        lastAskID[selected] = nil
        render()
        cardPanel.makeFirstResponder(terminal)
    }

    // MARK: polling

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        if shellStarted { rememberShellDirectory() }
        var eventAgent: Agent?

        for agent in Agent.allCases {
            if let say = NotchIO.readSay(agent), say.text != lastSay[agent]?.text {
                lastSay[agent] = say
                // Ignore stale feed lines from before this launch.
                if say.ts > launchTime { eventAgent = eventAgent ?? agent }
            }

            if let ask = NotchIO.readAsk(agent), ask.id != lastAskID[agent] {
                lastAskID[agent] = ask.id
                eventAgent = eventAgent ?? agent
            } else if NotchIO.readAsk(agent) == nil {
                lastAskID[agent] = nil
            }
        }

        if let eventAgent {
            select(eventAgent)
            if cardVisible { render() } else { showCard(autoLaunch: false) }
            return
        }

        if cardVisible {
            let book = NotchIO.readUsageBook()
            if book != lastUsage { render() }
        }
    }
}

private let launchTime = Date().timeIntervalSince1970

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = AppState.shared
app.run()
