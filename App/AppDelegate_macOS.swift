#if os(macOS)
import AppKit
import SwiftUI
import SteveAvatar3D
import SteveCore

/// Reads the Mac clipboard (image or text/link), queues it for Steve, and wakes
/// the app so the shared ingest handler summarizes or saves it.
@MainActor
func enqueueClipboardForSteve() {
    let pasteboard = NSPasteboard.general
    if let imageData = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
       let path = SteveSharedStorage.storeSharedImageData(imageData, fileName: "clipboard.png", fileExtension: "png") {
        let item = SharedIngestItem(kind: .image, filePath: path, source: "macClipboard")
        SteveSharedStorage.enqueueIngest(item)
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return
    }
    if let raw = pasteboard.string(forType: .string) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let item: SharedIngestItem
        if text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
           let url = URL(string: text),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            item = SharedIngestItem(kind: .link, urlString: text, source: "macClipboard")
        } else {
            item = SharedIngestItem(kind: .text, text: text, source: "macClipboard")
        }
        SteveSharedStorage.enqueueIngest(item)
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
    }
}

/// macOS menu bar agent: a status item that calls, hides, and opens Steve.
/// The 3D character lives in a stationary desktop panel; a separate compact
/// HUD panel opens for quick text and microphone input.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panel: FloatingAvatarPanel?
    private var desktopCompanion: DesktopCompanionController?
    private var notificationTokens: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let services = AppServices.shared
        desktopCompanion = DesktopCompanionController(services: services)
        setupStatusItem()
        observeNotifications()
    }

    func applicationWillTerminate(_ notification: Notification) {
        desktopCompanion?.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Steve")
            button.toolTip = "Steve"
        }
        let menu = NSMenu()
        let callItem = NSMenuItem(title: "Call Steve", action: #selector(callDesktopSteve), keyEquivalent: "")
        let hideItem = NSMenuItem(title: "Hide Steve", action: #selector(hideDesktopSteve), keyEquivalent: "")
        let toggleItem = NSMenuItem(title: "Show Floating Panel", action: #selector(togglePanel), keyEquivalent: "")
        let openItem = NSMenuItem(title: "Open Steve", action: #selector(showMainWindow), keyEquivalent: "o")
        let askItem = NSMenuItem(title: "Ask Steve…", action: #selector(askSteve), keyEquivalent: "a")
        let clipboardItem = NSMenuItem(title: "Send Clipboard to Steve", action: #selector(sendClipboardToSteve), keyEquivalent: "v")
        clipboardItem.keyEquivalentModifierMask = [.command, .shift]
        let quitItem = NSMenuItem(title: "Quit Steve", action: #selector(quit), keyEquivalent: "q")
        let items: [NSMenuItem] = [
            callItem, hideItem, .separator(),
            toggleItem, openItem, askItem, clipboardItem, .separator(), quitItem,
        ]
        for menuItem in items {
            menuItem.target = self
            menu.addItem(menuItem)
        }
        item.menu = menu
        statusItem = item
    }

    private func observeNotifications() {
        let center = NotificationCenter.default
        let toggleToken = center.addObserver(forName: .steveToggleAssistant, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.togglePanel()
            }
        }
        let callToken = center.addObserver(forName: .steveCallCompanion, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.desktopCompanion?.summon()
            }
        }
        let visibilityToken = center.addObserver(forName: .steveAvatarVisibilityChanged, object: nil, queue: .main) { [weak self] note in
            let visible = (note.userInfo?["visible"] as? Bool) ?? false
            Task { @MainActor [weak self] in
                if visible {
                    self?.showPanel()
                    // When the main window is active, the in-app stage shows
                    // Steve; the desktop companion is for requests started from
                    // the floating HUD or when another app is in front.
                    if !AppServices.shared.isUITestMode, self?.isMainWindowActive != true {
                        self?.desktopCompanion?.summon()
                    }
                } else {
                    self?.panel?.orderOut(nil)
                }
            }
        }
        let moveToken = center.addObserver(forName: .steveMoveCompanion, object: nil, queue: .main) { [weak self] note in
            let raw = (note.userInfo?["position"] as? String) ?? ""
            let position = SteveCompanionPosition(rawValue: raw) ?? .bottomRight
            Task { @MainActor [weak self] in
                self?.desktopCompanion?.move(to: position)
            }
        }
        let actionToken = center.addObserver(forName: .steveCompanionAction, object: nil, queue: .main) { [weak self] note in
            let raw = (note.userInfo?["action"] as? String) ?? ""
            Task { @MainActor [weak self] in
                self?.handleCompanionAction(raw)
            }
        }
        let focusToken = center.addObserver(forName: .steveFocusModeChanged, object: nil, queue: .main) { [weak self] note in
            let enabled = (note.userInfo?["enabled"] as? Bool) ?? false
            Task { @MainActor [weak self] in
                if enabled {
                    self?.desktopCompanion?.hide()
                }
            }
        }
        notificationTokens = [toggleToken, callToken, visibilityToken, moveToken, actionToken, focusToken]
    }

    private func handleCompanionAction(_ raw: String) {
        guard let action = SteveCompanionAction(rawValue: raw) else { return }
        switch action {
        case .bigger, .smaller:
            AppServices.shared.adjustAvatarScale(by: action == .bigger ? 0.1 : -0.1)
            desktopCompanion?.refreshPanelSize()
        case .comeHere:
            desktopCompanion?.move(to: .center)
        case .goToWindow:
            desktopCompanion?.moveNearFrontWindow()
        case .jump, .spin, .dance, .sit, .stand, .hide:
            desktopCompanion?.perform(action)
        }
    }

    /// Shows the compact HUD at the configured screen edge.
    private func showPanel() {
        if panel == nil {
            panel = FloatingAvatarPanel()
        }
        guard let panel else { return }
        panel.reposition(for: AppServices.shared.avatarConfig.anchorEdge)
        panel.orderFrontRegardless()
    }

    @objc private func togglePanel() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        } else {
            showPanel()
        }
    }

    private var isMainWindowActive: Bool {
        NSApp.windows.contains {
            $0.canBecomeMain
                && !($0 is FloatingAvatarPanel)
                && !($0 is DesktopCompanionPanel)
                && $0.isVisible
                && $0.isKeyWindow
        }
    }

    @objc private func callDesktopSteve() {
        desktopCompanion?.summon()
    }

    @objc private func hideDesktopSteve() {
        desktopCompanion?.hide()
    }

    @objc private func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is FloatingAvatarPanel) && !($0 is DesktopCompanionPanel) && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        } else if let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is FloatingAvatarPanel) && !($0 is DesktopCompanionPanel) }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func askSteve() {
        showMainWindow()
        NotificationCenter.default.post(name: .steveStartListening, object: nil)
    }

    @objc private func sendClipboardToSteve() {
        enqueueClipboardForSteve()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

/// Borderless, transparent floating panel that hosts the compact Steve HUD.
@MainActor
final class FloatingAvatarPanel: NSPanel {
    init() {
        let size = AdaptiveLayoutMetrics(isMac: true).floatingHUDSize
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        let services = AppServices.shared
        let content = FloatingAssistantContent()
            .steveEnvironment(services)
        contentView = NSHostingView(rootView: content)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Anchors the HUD to the configured edge of the active screen.
    func reposition(for edge: AnchorEdge) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let full = screen.frame
        let visible = screen.visibleFrame
        let size = frame.size
        let margin: CGFloat = 12
        let topClearance = max(screen.safeAreaInsets.top, 28)

        var origin: NSPoint
        switch edge {
        case .topIslandOrNotch:
            origin = NSPoint(x: full.midX - size.width / 2, y: full.maxY - size.height - topClearance - 4)
        case .leftEdge:
            origin = NSPoint(x: full.minX + margin, y: visible.midY - size.height / 2)
        case .rightEdge:
            origin = NSPoint(x: full.maxX - size.width - margin, y: visible.midY - size.height / 2)
        case .bottomEdge:
            origin = NSPoint(x: full.midX - size.width / 2, y: full.minY + margin)
        }
        origin.x = min(max(origin.x, full.minX + 4), full.maxX - size.width - 4)
        origin.y = min(max(origin.y, full.minY + 4), full.maxY - size.height - 4)
        setFrameOrigin(origin)
    }
}

/// Transparent always-on-top panel that carries only Steve's 3D character.
/// Clicks anywhere on the character call `onClick` without activating the app.
@MainActor
final class DesktopCompanionPanel: NSPanel {
    var onClick: (() -> Void)?

    init(size: CGSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = false
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            onClick?()
            return
        }
        super.sendEvent(event)
    }
}

/// Hosting view that accepts the first click even when another app is active
/// and shows a pointing-hand cursor over the character.
@MainActor
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// Drives the macOS desktop Steve: a fresh entrance animation at a random spot
/// on any screen, a calm stationary idle with no wandering, and the
/// click-to-leave animation.
@MainActor
final class DesktopCompanionController {
    private enum Phase {
        case hidden
        case entering
        case idle
        case moving
        case exiting
    }

    private static let baseAvatarSize = CGSize(width: 250, height: 310)

    private let services: AppServices
    private let model: DesktopCompanionModel
    private var panel: DesktopCompanionPanel?
    private var random = DesktopRandom()
    private var phase: Phase = .hidden
    private var timer: Timer?
    private var entrancePlan: DesktopEntrancePlan?
    private var entranceStartedAt: TimeInterval = 0
    private var moveFrom: CGPoint = .zero
    private var moveTo: CGPoint = .zero
    private var moveStartedAt: TimeInterval = 0
    private var exitPlan: DesktopExitPlan?
    private var exitStartedAt: TimeInterval = 0
    private var currentCenter: CGPoint = .zero
    private var currentSize = CGSize(width: baseAvatarSize.width, height: baseAvatarSize.height)
    private var lastEntranceStyle: DesktopEntranceStyle?
    private var screenToken: NSObjectProtocol?

    init(services: AppServices) {
        self.services = services
        let config = services.avatarConfig
        self.currentSize = Self.panelSize(for: config)
        self.model = DesktopCompanionModel(config: config)
        self.model.rig.setState(.idle)
        self.model.isSceneActive = false
        self.screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreensChanged()
            }
        }
    }

    func stop() {
        stopTimer()
        if let screenToken {
            NotificationCenter.default.removeObserver(screenToken)
            self.screenToken = nil
        }
        panel?.onClick = nil
        panel?.orderOut(nil)
        panel = nil
        phase = .hidden
    }

    /// Calls Steve: when hidden he enters with a fresh random animation and a
    /// random spot on any screen; when already visible he hops in answer.
    func summon() {
        guard !services.focusModeEnabled else { return }
        let config = services.avatarConfig
        let size = Self.panelSize(for: config)
        let screens = Self.screenFrames()
        ensurePanel()
        resizePanelIfNeeded(to: size)
        syncRig()

        if phase == .idle || phase == .entering || phase == .moving {
            model.rig.triggerHop()
            panel?.orderFrontRegardless()
            return
        }

        guard let spot = DesktopCompanionMotion.randomSpot(
            screens: screens,
            panelSize: size,
            using: &random
        ) else { return }
        let style = DesktopCompanionMotion.nextEntranceStyle(using: &random, avoiding: lastEntranceStyle)
        lastEntranceStyle = style
        beginEntrance(at: spot.point, screenFrame: spot.screenFrame, style: style)
    }

    /// Moves Steve to a requested corner or the center. When hidden he enters
    /// there with a fresh entrance animation; when visible he glides there.
    func move(to position: SteveCompanionPosition) {
        guard !services.focusModeEnabled else { return }
        let config = services.avatarConfig
        let size = Self.panelSize(for: config)
        ensurePanel()
        resizePanelIfNeeded(to: size)
        syncRig()
        let screens = Self.screenFrames()
        guard let firstScreen = screens.first else { return }
        let screen = screens.first(where: { $0.contains(currentCenter) }) ?? firstScreen
        let target = DesktopCompanionMotion.position(for: position, in: screen, panelSize: size)
        navigate(to: target, screenFrame: screen)
    }

    /// Moves Steve near the frontmost window of another app. Falls back to the
    /// bottom-right corner when no other window is visible.
    func moveNearFrontWindow() {
        guard !services.focusModeEnabled else { return }
        let config = services.avatarConfig
        let size = Self.panelSize(for: config)
        ensurePanel()
        resizePanelIfNeeded(to: size)
        syncRig()
        let screens = Self.screenFrames()
        guard let firstScreen = screens.first else { return }
        let screen = screens.first(where: { $0.contains(currentCenter) }) ?? firstScreen
        let target: CGPoint
        if let window = Self.frontWindowFrame(excluding: ProcessInfo.processInfo.processIdentifier) {
            target = DesktopCompanionMotion.nearWindowCenter(windowFrame: window, screenFrame: screen, panelSize: size)
        } else {
            target = DesktopCompanionMotion.position(for: .bottomRight, in: screen, panelSize: size)
        }
        navigate(to: target, screenFrame: screen)
    }

    /// Runs a character action such as jump, dance, sit, or hide. Hidden
    /// Steve enters at the center first so the action is visible.
    func perform(_ action: SteveCompanionAction) {
        guard !services.focusModeEnabled else { return }
        switch action {
        case .jump, .spin, .dance, .sit:
            let config = services.avatarConfig
            ensurePanel()
            resizePanelIfNeeded(to: Self.panelSize(for: config))
            syncRig()
            if phase == .hidden || phase == .exiting {
                move(to: .center)
            }
            model.rig.triggerCommand(action)
            applyPanelOpacity()
            panel?.orderFrontRegardless()
            startTimer()
        case .stand:
            model.rig.clearCommand()
        case .hide:
            hide()
        case .comeHere, .goToWindow, .bigger, .smaller:
            break
        }
    }

    /// Re-applies the configured panel size and opacity after a settings change.
    func refreshPanelSize() {
        let size = Self.panelSize(for: services.avatarConfig)
        ensurePanel()
        resizePanelIfNeeded(to: size)
        applyPanelOpacity()
    }

    private func navigate(to target: CGPoint, screenFrame: CGRect) {
        if phase == .hidden || phase == .exiting {
            let style = DesktopCompanionMotion.nextEntranceStyle(using: &random, avoiding: lastEntranceStyle)
            lastEntranceStyle = style
            beginEntrance(at: target, screenFrame: screenFrame, style: style)
            return
        }

        if services.isUITestMode {
            stopTimer()
            entrancePlan = nil
            exitPlan = nil
            model.entranceProgress = 1
            model.exitProgress = 0
            model.isExiting = false
            model.isWalking = false
            model.facingLeft = false
            phase = .idle
            currentCenter = target
            positionPanel(center: currentCenter)
            applyPanelOpacity()
            panel?.orderFrontRegardless()
            return
        }

        entrancePlan = nil
        exitPlan = nil
        model.entranceProgress = 1
        model.exitProgress = 0
        model.isExiting = false
        model.isWalking = false
        model.isSceneActive = true
        moveFrom = currentCenter
        moveTo = target
        moveStartedAt = Date().timeIntervalSinceReferenceDate
        model.facingLeft = target.x < currentCenter.x - 0.5
        phase = .moving
        applyPanelOpacity()
        panel?.orderFrontRegardless()
        startTimer()
    }

    private func beginEntrance(at destination: CGPoint, screenFrame: CGRect, style: DesktopEntranceStyle) {
        let plan = DesktopCompanionMotion.makeEntrancePlan(
            style: style,
            destination: destination,
            screenFrame: screenFrame,
            panelSize: currentSize,
            using: &random
        )
        applyPanelOpacity()
        entrancePlan = plan
        exitPlan = nil
        model.entranceStyle = style
        model.entranceProgress = services.isUITestMode ? 1 : 0
        model.exitProgress = 0
        model.isExiting = false
        model.isWalking = false
        model.facingLeft = false

        if services.isUITestMode {
            model.isSceneActive = false
            phase = .idle
            currentCenter = plan.destination
            positionPanel(center: currentCenter)
            model.time = Date().timeIntervalSinceReferenceDate
            panel?.orderFrontRegardless()
            return
        }

        model.isSceneActive = true
        phase = .entering
        let now = Date().timeIntervalSinceReferenceDate
        entranceStartedAt = now
        model.time = now
        currentCenter = plan.start
        positionPanel(center: currentCenter)
        panel?.orderFrontRegardless()
        startTimer()
    }

    /// Clicking the character sends him off the nearest outer screen edge and
    /// hides the panel.
    func hide() {
        guard phase == .entering || phase == .idle || phase == .moving else { return }
        if services.isUITestMode {
            finishHide()
            return
        }
        guard let plan = DesktopCompanionMotion.makeExitPlan(
            from: currentCenter,
            screens: Self.screenFrames(),
            panelSize: currentSize
        ) else {
            finishHide()
            return
        }
        exitPlan = plan
        exitStartedAt = Date().timeIntervalSinceReferenceDate
        phase = .exiting
        model.isExiting = true
        model.exitProgress = 0
        model.isWalking = false
        startTimer()
    }

    private func finishHide() {
        stopTimer()
        panel?.orderOut(nil)
        phase = .hidden
        entrancePlan = nil
        exitPlan = nil
        moveFrom = .zero
        moveTo = .zero
        model.entranceProgress = 1
        model.exitProgress = 0
        model.isExiting = false
        model.isWalking = false
        model.facingLeft = false
        model.isSceneActive = false
        model.rig.clearCommand()
        model.rig.setState(.idle)
    }

    private func applyPanelOpacity() {
        let opacity = min(max(services.desktopCompanionOpacity, 0.3), 1.0)
        panel?.alphaValue = CGFloat(opacity)
    }

    private static func frontWindowFrame(excluding pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let mainHeight = NSScreen.screens.first?.frame.height else { return nil }
        for info in list {
            guard let pidNumber = info[kCGWindowOwnerPID as String] as? NSNumber,
                  pidNumber.int32Value != pid else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = info[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue > 0.05 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let cgRect = CGRect(
                x: bounds["X"] ?? 0,
                y: bounds["Y"] ?? 0,
                width: bounds["Width"] ?? 0,
                height: bounds["Height"] ?? 0
            )
            guard cgRect.width >= 180, cgRect.height >= 120 else { continue }
            return CGRect(
                x: cgRect.minX,
                y: mainHeight - cgRect.maxY,
                width: cgRect.width,
                height: cgRect.height
            )
        }
        return nil
    }

    private func ensurePanel() {
        guard panel == nil else { return }
        let newPanel = DesktopCompanionPanel(size: currentSize)
        newPanel.alphaValue = CGFloat(min(max(services.desktopCompanionOpacity, 0.3), 1.0))
        let hosting = FirstMouseHostingView(rootView: DesktopCompanionView(model: model, onDropFiles: { [weak self] urls in
            guard let self else { return }
            let imageExtensions = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp"]
            for url in urls {
                let fileExtension = url.pathExtension.lowercased()
                if imageExtensions.contains(fileExtension),
                   let data = try? Data(contentsOf: url) {
                    self.services.assistant.sendImage(data: data, mode: .explain)
                } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                    let item = SharedIngestItem(kind: .text, text: text, source: "dragDrop")
                    self.services.assistant.ingest(item)
                } else {
                    let item = SharedIngestItem(kind: .link, urlString: url.path, source: "dragDrop")
                    self.services.assistant.ingest(item)
                }
            }
        }, highContrast: services.highContrastEnabled))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.autoresizingMask = [.width, .height]
        newPanel.contentView = hosting
        newPanel.invalidateCursorRects(for: hosting)
        newPanel.onClick = { [weak self] in
            self?.hide()
        }
        panel = newPanel
    }

    private func resizePanelIfNeeded(to size: CGSize) {
        guard size != currentSize else { return }
        currentSize = size
        panel?.setContentSize(size)
        if phase != .hidden {
            currentCenter = DesktopCompanionMotion.clampToScreens(
                center: currentCenter,
                screens: Self.screenFrames(),
                panelSize: currentSize
            )
            positionPanel(center: currentCenter)
        }
    }

    private func positionPanel(center: CGPoint) {
        guard let panel else { return }
        panel.setFrameOrigin(
            CGPoint(
                x: center.x - currentSize.width / 2,
                y: center.y - currentSize.height / 2
            )
        )
    }

    private func syncRig() {
        let config = services.avatarConfig
        if model.rig.config != config {
            model.rig.updateConfig(config)
        }
        let shared = services.avatarController.state
        let mirrored: AvatarState
        switch shared {
        case .listening, .thinking, .speaking, .emerging:
            mirrored = shared
        case .dormant, .idle, .dismissing:
            mirrored = .idle
        }
        model.rig.setState(mirrored)
    }

    private func handleScreensChanged() {
        let config = services.avatarConfig
        let size = Self.panelSize(for: config)
        resizePanelIfNeeded(to: size)
        guard phase != .hidden else { return }
        currentCenter = DesktopCompanionMotion.clampToScreens(
            center: currentCenter,
            screens: Self.screenFrames(),
            panelSize: currentSize
        )
        if phase == .moving {
            phase = .idle
            model.facingLeft = false
        }
        positionPanel(center: currentCenter)
    }

    private func startTimer() {
        guard timer == nil, !services.isUITestMode else { return }
        let newTimer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard phase != .hidden else {
            stopTimer()
            return
        }
        let now = Date().timeIntervalSinceReferenceDate
        model.time = now
        syncRig()

        let config = services.avatarConfig
        let size = Self.panelSize(for: config)
        if size != currentSize {
            resizePanelIfNeeded(to: size)
        }
        applyPanelOpacity()

        switch phase {
        case .entering:
            guard let plan = entrancePlan else {
                finishHide()
                return
            }
            let progress = min(max((now - entranceStartedAt) / max(0.01, plan.duration), 0), 1)
            model.entranceProgress = progress
            model.isWalking = false
            currentCenter = DesktopCompanionMotion.entrancePosition(for: plan, progress: progress)
            positionPanel(center: currentCenter)
            if progress >= 1 {
                phase = .idle
                model.entranceProgress = 1
                currentCenter = plan.destination
                positionPanel(center: currentCenter)
            }
        case .idle:
            // Steve stays at his summoned spot and only breathes and blinks.
            model.isWalking = false
            model.facingLeft = false
        case .moving:
            let duration = DesktopCompanionMotion.moveDuration
            let progress = min(max((now - moveStartedAt) / max(0.01, duration), 0), 1)
            currentCenter = DesktopCompanionMotion.movePosition(from: moveFrom, to: moveTo, progress: progress)
            positionPanel(center: currentCenter)
            model.isWalking = false
            if progress >= 1 {
                currentCenter = moveTo
                positionPanel(center: currentCenter)
                model.facingLeft = false
                phase = .idle
            }
        case .exiting:
            guard let plan = exitPlan else {
                finishHide()
                return
            }
            let progress = min(max((now - exitStartedAt) / max(0.01, plan.duration), 0), 1)
            model.exitProgress = progress
            currentCenter = DesktopCompanionMotion.exitPosition(for: plan, progress: progress)
            positionPanel(center: currentCenter)
            if progress >= 1 {
                finishHide()
            }
        case .hidden:
            stopTimer()
        }
    }

    private static func panelSize(for config: AvatarConfig) -> CGSize {
        let scale = CGFloat(config.scale)
        return CGSize(width: baseAvatarSize.width * scale, height: baseAvatarSize.height * scale)
    }

    private static func screenFrames() -> [CGRect] {
        let frames = NSScreen.screens.map(\.visibleFrame).filter { $0.width > 1 && $0.height > 1 }
        guard !frames.isEmpty else {
            return [NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)]
        }
        return frames
    }
}
#endif
