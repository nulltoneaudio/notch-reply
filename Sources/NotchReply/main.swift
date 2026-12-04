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

private let cardWidth: CGFloat = 340
private let cardHeight: CGFloat = 236

private let hotKeyHandler: EventHandlerUPP = { _, _, _ in
    DispatchQueue.main.async { AppState.shared.toggleCard() }
    return noErr
}

final class RobotView: NSView {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?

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
    override func mouseDown(with event: NSEvent) { onClick?() }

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

final class FieldWell: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.13).cgColor
    }
    required init?(coder: NSCoder) { fatalError("not used") }
}

final class AppState: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    static let shared = AppState()

    private var robotPanel: NSPanel!
    private var robotView: RobotView!
    private var cardPanel: NSPanel!
    private var cardContent: NSView!

    private var headerLabel: NSTextField!
    private var messageLabel: NSTextField!
    private var questionLabel: NSTextField!
    private var optionsStack: NSStackView!
    private var fieldWell: FieldWell!
    private var input: NSTextField!
    private var sendButton: NSButton!
    private var openButton: NSButton!
    private var closeButton: NSButton!

    private var statusItem: NSStatusItem!
    private var hotKeyRef: EventHotKeyRef?
    private var pollTimer: Timer?

    private var currentAsk: Ask?
    private var composeMode = false
    private var cardVisible = false
    private var robotExpanded = false
    private var lastSay: String?

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotchPaths.ensureDir()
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
            self?.hideCard()
        }

        NotchIO.log("robot started pid=\(getpid())")
    }

    // MARK: robot

    private func buildRobot() {
        let frame = NSRect(
            x: screenMidX() - 118,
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
        panel.isMovable = false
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
        panel.contentView = robotView
        panel.orderFrontRegardless()
    }

    private func setRobotExpanded(_ expanded: Bool) {
        guard expanded != robotExpanded else { return }
        robotExpanded = expanded
        slideRobot(to: expanded ? robotFull : robotPeek)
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
        panel.hasShadow = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        cardPanel = panel

        // NSGlassEffectView draws nothing inside a borderless transparent
        // panel, so the card uses the popover material system panels use.
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 26
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        effect.autoresizingMask = [.width, .height]
        panel.contentView = effect
        let content = effect
        cardContent = content

        headerLabel = NSTextField(labelWithString: "FREEBUFF")
        headerLabel.font = .systemFont(ofSize: 10, weight: .bold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.frame = NSRect(x: 20, y: cardHeight - 32, width: 200, height: 14)
        content.addSubview(headerLabel)

        closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Dismiss")!,
            target: self,
            action: #selector(closeClicked)
        )
        closeButton.isBordered = false
        closeButton.contentTintColor = .tertiaryLabelColor
        closeButton.frame = NSRect(x: cardWidth - 40, y: cardHeight - 36, width: 20, height: 20)
        content.addSubview(closeButton)

        messageLabel = NSTextField(labelWithString: "")
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.maximumNumberOfLines = 2
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.cell?.wraps = true
        messageLabel.cell?.isScrollable = false
        messageLabel.frame = NSRect(x: 20, y: 166, width: cardWidth - 40, height: 32)
        content.addSubview(messageLabel)

        questionLabel = NSTextField(labelWithString: "")
        questionLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        questionLabel.textColor = .labelColor
        questionLabel.maximumNumberOfLines = 2
        questionLabel.lineBreakMode = .byWordWrapping
        questionLabel.cell?.wraps = true
        questionLabel.cell?.isScrollable = false
        questionLabel.frame = NSRect(x: 20, y: 122, width: cardWidth - 40, height: 38)
        content.addSubview(questionLabel)

        optionsStack = NSStackView(frame: NSRect(x: 20, y: 92, width: cardWidth - 40, height: 26))
        optionsStack.orientation = .horizontal
        optionsStack.spacing = 8
        content.addSubview(optionsStack)

        fieldWell = FieldWell(frame: NSRect(x: 16, y: 52, width: cardWidth - 32, height: 34))
        content.addSubview(fieldWell)

        input = NSTextField(frame: NSRect(x: 12, y: 7, width: cardWidth - 80, height: 20))
        input.placeholderString = "Ask or reply…"
        input.font = .systemFont(ofSize: 13)
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.textColor = .labelColor
        input.delegate = self
        fieldWell.addSubview(input)

        sendButton = NSButton(
            image: NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: "Send")!,
            target: self,
            action: #selector(sendClicked)
        )
        sendButton.isBordered = false
        sendButton.contentTintColor = .controlAccentColor
        sendButton.frame = NSRect(x: fieldWell.frame.width - 32, y: 5, width: 24, height: 24)
        fieldWell.addSubview(sendButton)

        let divider = NSBox(frame: NSRect(x: 18, y: 44, width: cardWidth - 36, height: 1))
        divider.boxType = .separator
        content.addSubview(divider)

        openButton = NSButton(title: "Open Freebuff", target: self, action: #selector(openFreebuff))
        openButton.bezelStyle = .push
        openButton.controlSize = .small
        openButton.font = .systemFont(ofSize: 11, weight: .medium)
        openButton.frame = NSRect(x: 18, y: 12, width: 116, height: 26)
        content.addSubview(openButton)
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "text.bubble",
            accessibilityDescription: "Freebuff"
        )
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Freebuff…  ⌃⌥R", action: #selector(openFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Freebuff app", action: #selector(openFreebuff), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items { item.target = self }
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

    private func cardFrame() -> NSRect {
        var x = screenMidX() - 118 + robotWidth / 2 - cardWidth / 2
        if let screen = mainScreen() {
            x = min(max(x, screen.frame.minX + 12), screen.frame.maxX - cardWidth - 12)
        }
        let y = topEdge() - robotFull - cardHeight - 8
        return NSRect(x: x, y: y, width: cardWidth, height: cardHeight)
    }

    // MARK: card state

    private func render() {
        let say = NotchIO.readSay()
        if let say { lastSay = say.text }

        if let ask = currentAsk {
            messageLabel.stringValue = "Needs your answer"
            questionLabel.stringValue = ask.text
        } else {
            messageLabel.stringValue = lastSay ?? "Idle — nothing waiting on you."
            questionLabel.stringValue = "Ask me anything, or open Freebuff."
        }

        for view in optionsStack.arrangedSubviews {
            optionsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for option in currentAsk?.options ?? [] {
            let button = NSButton(title: option, target: self, action: #selector(optionClicked(_:)))
            button.bezelStyle = .push
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11, weight: .medium)
            optionsStack.addArrangedSubview(button)
        }
        optionsStack.isHidden = optionsStack.arrangedSubviews.isEmpty

        updateStatusIcon()
    }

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
        cardPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        cardPanel.makeFirstResponder(input)
    }

    private func hideCard() {
        guard cardVisible else { return }
        cardVisible = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            cardPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.cardVisible else { return }
            self.cardPanel.orderOut(nil)
        })
    }

    private func updateStatusIcon() {
        let pending = currentAsk != nil
        statusItem.button?.image = NSImage(
            systemSymbolName: pending ? "text.bubble.fill" : "text.bubble",
            accessibilityDescription: pending ? "Question waiting" : "Freebuff"
        )
    }

    private func focusInput() {
        cardPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        cardPanel.makeFirstResponder(input)
    }

    // MARK: actions

    func toggleCard() {
        if cardVisible { hideCard() } else { showCard() }
    }

    @objc private func openFromMenu() { showCard() }
    @objc private func closeClicked() { hideCard() }
    @objc private func quit() { NSApp.terminate(nil) }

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

    private func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { NSSound.beep(); return }

        let replyID = (composeMode || currentAsk == nil) ? "compose" : (currentAsk!.id)
        NotchIO.write(Reply(id: replyID, text: text), to: NotchPaths.replyFile)
        NotchIO.log("reply \(replyID): \(text.prefix(120))")

        if !composeMode { try? FileManager.default.removeItem(at: NotchPaths.askFile) }
        composeMode = false
        currentAsk = nil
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
        let say = NotchIO.readSay()
        if let say, say.text != lastSay {
            lastSay = say.text
            if !cardVisible && say.ts > Date().timeIntervalSince1970 - 6 {
                showCard()
            } else if cardVisible {
                render()
            }
        }

        if let ask = NotchIO.readAsk() {
            if ask.id != currentAsk?.id || composeMode {
                composeMode = false
                currentAsk = ask
                NotchIO.log("showing ask \(ask.id)")
                if cardVisible { render() } else { showCard() }
            }
        } else if currentAsk != nil && !composeMode {
            currentAsk = nil
            NotchIO.log("ask cleared")
            if cardVisible { render() }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = AppState.shared
app.run()
