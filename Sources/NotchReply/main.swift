import AppKit
import Carbon.HIToolbox
import NotchShared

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

private let cardWidth: CGFloat = 360
private let cardHeight: CGFloat = 384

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
}

private func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .monospacedDigitSystemFont(ofSize: size, weight: weight)
}

/// A borderless panel refuses key status, which is why the text field could
/// never take keystrokes. Borderless windows have to opt in explicitly.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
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
    /// the robot can be placed without the composer popping up.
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

// MARK: - composer well

final class FieldWell: NSView {
    var onFocus: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseDown(with event: NSEvent) { onFocus?() }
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

// MARK: - app

final class AppState: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    static let shared = AppState()

    private var robotPanel: NSPanel!
    private var robotView: RobotView!
    private var cardPanel: KeyPanel!
    private var cardContent: NSView!

    private var agentPopUp: NSPopUpButton!
    private var messageLabel: NSTextField!
    private var questionLabel: NSTextField!
    private var optionsStack: NSStackView!
    private var topDivider: NSBox!
    private var bottomDivider: NSBox!
    private var sessionBar: UsageBar!
    private var weekBar: UsageBar!
    private var sessionLabel: NSTextField!
    private var weekLabel: NSTextField!
    private var sessionValue: NSTextField!
    private var weekValue: NSTextField!
    private var fieldWell: FieldWell!
    private var input: NSTextField!
    private var sendButton: NSButton!
    private var openButton: NSButton!
    private var targetLabel: NSTextField!
    private var closeButton: NSButton!

    private var statusItem: NSStatusItem!
    private var moveMenuItem: NSMenuItem!
    private var hotKeyRef: EventHotKeyRef?
    private var pollTimer: Timer?

    private var selected: Agent = .freebuff
    private var currentAsk: Ask?
    private var cardVisible = false
    private var robotExpanded = false
    private var robotUnlocked = false
    private var lastSay: [Agent: Say] = [:]
    private var lastAskID: [Agent: String] = [:]
    private var lastUsage: UsageBook?
    /// Current card height; the flow layout in `layoutCard()` owns it.
    private var cardHeightNow: CGFloat = cardHeight

    private static let agentDefaultsKey = "agent.selected"
    private static let robotXKey = "robot.x"
    private static let robotUnlockedKey = "robot.unlocked"

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotchPaths.ensureDir()
        selected = Agent(name: UserDefaults.standard.string(forKey: Self.agentDefaultsKey))
        if let override = argument(named: "--agent") { selected = Agent(name: override) }
        robotUnlocked = UserDefaults.standard.bool(forKey: Self.robotUnlockedKey)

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
            // A pending question stays put: you often click into the terminal to
            // read it before answering.
            guard let self, self.currentAsk == nil else { return }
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
        // without that the composer could never be typed into.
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
        cardPanel = panel

        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            NotchIO.log("card became key")
            guard let self else { return }
            self.render()
            self.cardPanel.makeFirstResponder(self.input)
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

        // feed
        messageLabel = NSTextField(labelWithString: "")
        messageLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        messageLabel.textColor = Ink.secondary
        messageLabel.maximumNumberOfLines = 2
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.cell?.wraps = true
        messageLabel.cell?.isScrollable = false
        messageLabel.frame = NSRect(x: 16, y: cardHeight - 82, width: cardWidth - 32, height: 32)
        content.addSubview(messageLabel)

        questionLabel = NSTextField(labelWithString: "")
        questionLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        questionLabel.textColor = Ink.primary
        questionLabel.maximumNumberOfLines = 2
        questionLabel.lineBreakMode = .byWordWrapping
        questionLabel.cell?.wraps = true
        questionLabel.cell?.isScrollable = false
        questionLabel.frame = NSRect(x: 16, y: cardHeight - 124, width: cardWidth - 32, height: 40)
        content.addSubview(questionLabel)

        optionsStack = NSStackView(frame: NSRect(x: 16, y: cardHeight - 156, width: cardWidth - 32, height: 26))
        optionsStack.orientation = .horizontal
        optionsStack.spacing = 8
        content.addSubview(optionsStack)

        topDivider = divider(at: 0)
        content.addSubview(topDivider)

        // usage
        sessionLabel = monoLabel(size: 9, weight: .medium, color: Ink.tertiary)
        sessionLabel.frame = NSRect(x: 16, y: cardHeight - 192, width: 220, height: 12)
        content.addSubview(sessionLabel)

        sessionValue = monoLabel(size: 11, weight: .medium, color: Ink.secondary)
        sessionValue.alignment = .right
        sessionValue.frame = NSRect(x: cardWidth - 96, y: cardHeight - 193, width: 80, height: 13)
        content.addSubview(sessionValue)

        sessionBar = UsageBar(frame: NSRect(x: 16, y: cardHeight - 210, width: cardWidth - 32, height: 6))
        content.addSubview(sessionBar)

        weekLabel = monoLabel(size: 9, weight: .medium, color: Ink.tertiary)
        weekLabel.frame = NSRect(x: 16, y: cardHeight - 236, width: 220, height: 12)
        content.addSubview(weekLabel)

        weekValue = monoLabel(size: 11, weight: .medium, color: Ink.secondary)
        weekValue.alignment = .right
        weekValue.frame = NSRect(x: cardWidth - 96, y: cardHeight - 237, width: 80, height: 13)
        content.addSubview(weekValue)

        weekBar = UsageBar(frame: NSRect(x: 16, y: cardHeight - 254, width: cardWidth - 32, height: 6))
        content.addSubview(weekBar)

        bottomDivider = divider(at: 0)
        content.addSubview(bottomDivider)

        // composer
        fieldWell = FieldWell(frame: NSRect(x: 16, y: 76, width: cardWidth - 32, height: 34))
        content.addSubview(fieldWell)

        input = NSTextField(frame: NSRect(x: 12, y: 7, width: cardWidth - 32 - 52, height: 20))
        input.font = NSFont.systemFont(ofSize: 13)
        input.isBezeled = false
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.isEditable = true
        input.isSelectable = true
        input.refusesFirstResponder = false
        input.textColor = Ink.primary
        input.delegate = self
        fieldWell.addSubview(input)
        fieldWell.onFocus = { [weak self] in
            guard let self else { return }
            self.cardPanel.makeKeyAndOrderFront(nil)
            self.cardPanel.makeFirstResponder(self.input)
        }

        sendButton = NSButton(
            image: NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: "Send")!,
            target: self,
            action: #selector(sendClicked)
        )
        sendButton.isBordered = false
        sendButton.contentTintColor = Ink.teal
        sendButton.frame = NSRect(x: fieldWell.frame.width - 32, y: 5, width: 24, height: 24)
        fieldWell.addSubview(sendButton)

        // footer
        openButton = NSButton(title: "Open Freebuff", target: self, action: #selector(openFreebuff))
        openButton.bezelStyle = .push
        openButton.controlSize = .small
        openButton.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        openButton.frame = NSRect(x: 16, y: 36, width: 118, height: 24)
        content.addSubview(openButton)

        targetLabel = monoLabel(size: 10, weight: .medium, color: Ink.tertiary)
        targetLabel.alignment = .right
        targetLabel.frame = NSRect(x: cardWidth - 176, y: 40, width: 160, height: 14)
        content.addSubview(targetLabel)

        layoutCard()
    }

    /// Everything hangs off one vertical cursor, so the card can lose the
    /// options row without leaving a hole behind.
    private func layoutCard() {
        let hasOptions = !optionsStack.arrangedSubviews.isEmpty

        var height: CGFloat = 16
        height += 26 + 12 + 30 + 8 + 40 + 10
        if hasOptions { height += 26 }
        height += 14 + 1 + 14
        height += 12 + 6 + 6 + 14
        height += 12 + 6 + 6 + 14
        height += 1 + 14
        height += 34 + 18 + 24 + 16

        if abs(height - cardHeightNow) > 0.5 {
            cardHeightNow = height
            let frame = cardFrame()
            cardPanel.setFrame(frame, display: false)
            cardContent.frame = NSRect(origin: .zero, size: frame.size)
        }

        var cursor = cardHeightNow - 16

        cursor -= 26
        agentPopUp.frame = NSRect(x: 14, y: cursor, width: 150, height: 26)
        closeButton.frame = NSRect(x: cardWidth - 38, y: cursor + 3, width: 20, height: 20)
        cursor -= 12

        cursor -= 30
        messageLabel.frame = NSRect(x: 16, y: cursor, width: cardWidth - 32, height: 30)
        cursor -= 8

        cursor -= 40
        questionLabel.frame = NSRect(x: 16, y: cursor, width: cardWidth - 32, height: 40)
        cursor -= 10

        if hasOptions {
            cursor -= 26
            optionsStack.frame = NSRect(x: 16, y: cursor, width: cardWidth - 32, height: 26)
        }

        cursor -= 14
        topDivider.frame = NSRect(x: 18, y: cursor, width: cardWidth - 36, height: 1)
        cursor -= 14

        cursor -= 12
        sessionLabel.frame = NSRect(x: 16, y: cursor, width: 240, height: 12)
        sessionValue.frame = NSRect(x: cardWidth - 96, y: cursor - 1, width: 80, height: 13)
        cursor -= 12
        sessionBar.frame = NSRect(x: 16, y: cursor, width: cardWidth - 32, height: 6)
        cursor -= 14

        cursor -= 12
        weekLabel.frame = NSRect(x: 16, y: cursor, width: 240, height: 12)
        weekValue.frame = NSRect(x: cardWidth - 96, y: cursor - 1, width: 80, height: 13)
        cursor -= 12
        weekBar.frame = NSRect(x: 16, y: cursor, width: cardWidth - 32, height: 6)
        cursor -= 14

        bottomDivider.frame = NSRect(x: 18, y: cursor, width: cardWidth - 36, height: 1)
        cursor -= 14

        cursor -= 34
        fieldWell.frame = NSRect(x: 16, y: cursor, width: cardWidth - 32, height: 34)
        input.frame = NSRect(x: 12, y: 7, width: cardWidth - 32 - 52, height: 20)
        sendButton.frame = NSRect(x: cardWidth - 64, y: 5, width: 24, height: 24)
        cursor -= 18

        cursor -= 24
        openButton.frame = NSRect(x: 16, y: cursor, width: 118, height: 24)
        targetLabel.frame = NSRect(x: cardWidth - 176, y: cursor + 5, width: 160, height: 14)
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

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "text.bubble",
            accessibilityDescription: "Freebuff"
        )
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Notch Reply…  ⌃⌥R", action: #selector(openFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Freebuff app", action: #selector(openFreebuff), keyEquivalent: ""))
        menu.addItem(.separator())

        moveMenuItem = NSMenuItem(title: "", action: #selector(toggleRobotLock), keyEquivalent: "")
        menu.addItem(moveMenuItem)
        menu.addItem(NSMenuItem(title: "Reset robot position", action: #selector(resetRobotPosition), keyEquivalent: ""))
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items { item.target = self }
        updateMoveMenuItem()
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
        var x = robotLeft() + robotWidth / 2 - cardWidth / 2
        if let screen = mainScreen() {
            x = min(max(x, screen.frame.minX + 12), screen.frame.maxX - cardWidth - 12)
        }
        let y = topEdge() - robotFull - cardHeightNow - 8
        return NSRect(x: x, y: y, width: cardWidth, height: cardHeightNow)
    }

    // MARK: card state

    private func render() {
        currentAsk = NotchIO.readAsk(selected)
        let say = lastSay[selected] ?? NotchIO.readSay(selected)
        if let say { lastSay[selected] = say }

        if let ask = currentAsk {
            messageLabel.stringValue = "\(selected.tag) NEEDS YOUR ANSWER"
            messageLabel.textColor = selected == .claude ? Ink.claude : Ink.teal
            questionLabel.stringValue = ask.text
        } else {
            messageLabel.stringValue = say?.text ?? "Idle — nothing waiting on you."
            messageLabel.textColor = Ink.secondary
            questionLabel.stringValue = "Ask \(selected.displayName) anything."
        }

        for view in optionsStack.arrangedSubviews {
            optionsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for option in currentAsk?.options ?? [] {
            let button = NSButton(title: option, target: self, action: #selector(optionClicked(_:)))
            button.bezelStyle = .push
            button.controlSize = .small
            button.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            optionsStack.addArrangedSubview(button)
        }
        optionsStack.isHidden = optionsStack.arrangedSubviews.isEmpty

        let book = NotchIO.readUsageBook()
        lastUsage = book
        apply(usage: book.usage(for: selected))

        layoutCard()

        openButton.isHidden = selected == .claude
        targetLabel.stringValue = currentAsk != nil
            ? "↩ reply to \(selected.displayName)"
            : "↩ send to \(selected.displayName)"
        input.placeholderAttributedString = NSAttributedString(
            string: currentAsk != nil ? "Type your answer…" : "Message \(selected.displayName)…",
            attributes: [.foregroundColor: Ink.tertiary, .font: NSFont.systemFont(ofSize: 13)]
        )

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

        sessionLabel.stringValue = usage.sessionReset.map { "SESSION · RESETS \($0.uppercased())" } ?? "SESSION"
        weekLabel.stringValue = usage.weekReset.map { "WEEK · RESETS \($0.uppercased())" } ?? "WEEK"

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
            accessibilityDescription: pending ? "Question waiting" : "Notch Reply"
        )
    }

    // MARK: show / hide

    private func showCard() {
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
        cardPanel.makeFirstResponder(input)

        // The first request can be dropped if it races the app launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.cardVisible, !self.cardPanel.isKeyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.cardPanel.makeKey()
            self.cardPanel.makeFirstResponder(self.input)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            let keyAtShow = self.cardPanel.isKeyWindow
            let responder = self.cardPanel.firstResponder is NSTextView ? "field" : "\(type(of: self.cardPanel.firstResponder))"
            // The system only grants activation on real user input, so a card
            // that popped on its own can come up unfocused. Say so instead of
            // showing a field that silently swallows keystrokes.
            if !keyAtShow {
                self.input.placeholderAttributedString = NSAttributedString(
                    string: "Click here to type…",
                    attributes: [.foregroundColor: Ink.tertiary, .font: NSFont.systemFont(ofSize: 13)]
                )
            }

            NotchIO.log(
                "card key atShow=\(keyAtShow) responder=\(responder) "
                + "policy=\(NSApp.activationPolicy().rawValue) active=\(NSApp.isActive) "
                + "canKey=\(self.cardPanel.canBecomeKey) mask=\(self.cardPanel.styleMask.rawValue) "
                + "frame=\(self.cardPanel.frame)"
            )
        }
    }

    private func hideCard() {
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
            // regular while visible or the app deactivates and the composer
            // loses the keyboard.
            NSApp.setActivationPolicy(.accessory)
        })
    }

    // MARK: actions

    func toggleCard() {
        if cardVisible { hideCard() } else { showCard() }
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

    @objc private func resetRobotPosition() {
        let left = screenMidX() - robotOffset
        setRobotLeft(left)
        NotchIO.log("robot reset x=\(Int(left))")
    }

    @objc private func agentChanged() {
        let index = agentPopUp.indexOfSelectedItem
        guard index >= 0, index < Agent.allCases.count else { return }
        selected = Agent.allCases[index]
        UserDefaults.standard.set(selected.rawValue, forKey: Self.agentDefaultsKey)
        NotchIO.log("agent -> \(selected.rawValue)")
        render()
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

    @objc private func optionClicked(_ sender: NSButton) { submit(sender.title) }
    @objc private func sendClicked() { submit(input.stringValue) }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit(input.stringValue)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            hideCard()
            return true
        }
        return false
    }

    /// With a question open for the selected agent the text answers it; with
    /// nothing open it is queued for that agent's loop (`notch next`).
    private func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { NSSound.beep(); return }

        if let ask = currentAsk {
            NotchIO.write(Reply(id: ask.id, text: text, source: selected), to: NotchPaths.replyFile)
            try? FileManager.default.removeItem(at: NotchPaths.askFile(selected))
            NotchIO.log("reply \(selected.rawValue) \(ask.id): \(text.prefix(120))")
            currentAsk = nil
        } else {
            NotchIO.write(PanelMessage(text: text, source: selected), to: NotchPaths.inboxFile(selected))
            NotchIO.log("message \(selected.rawValue): \(text.prefix(120))")
        }

        input.stringValue = ""
        hideCard()
    }

    // MARK: polling

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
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
            if cardVisible { render() } else { showCard() }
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
