import Foundation

/// What the user shared into Steve from another app, Shortcut, deep link, or
/// the Mac clipboard.
public enum SharedIngestKind: String, Codable, Hashable, Sendable {
    case text
    case link
    case image
}

/// One item waiting for Steve to process. Images reference a file copied into
/// the shared App Group container so large data does not live in UserDefaults.
public struct SharedIngestItem: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var kind: SharedIngestKind
    public var text: String?
    public var urlString: String?
    public var filePath: String?
    public var source: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: SharedIngestKind,
        text: String? = nil,
        urlString: String? = nil,
        filePath: String? = nil,
        source: String = "share",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.urlString = urlString
        self.filePath = filePath
        self.source = source
        self.createdAt = createdAt
    }

    /// Prompt sent to the assistant for shared text or links.
    public var summaryPrompt: String {
        switch kind {
        case .text:
            let body = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "I shared this text with you from another app. Summarize it briefly, then say what you can do with it:\n\n\(String(body.prefix(6000)))"
        case .link:
            let target = (urlString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "I shared this link with you: \(target). Summarize what it is about if you can, or tell me it needs to be opened first."
        case .image:
            return "I shared an image with you. Summarize what it shows."
        }
    }
}

public extension Notification.Name {
    /// Posted when an AppIntent or deep link enqueues a prompt for Steve.
    static let stevePendingPrompt = Notification.Name("com.steve.assistant.pendingPrompt")
    /// Posted when an AppIntent or Control Center control asks Steve to start listening.
    static let steveStartListening = Notification.Name("com.steve.assistant.startListening")
    /// Posted by the macOS menu bar item to toggle the floating Steve panel.
    static let steveToggleAssistant = Notification.Name("com.steve.assistant.toggleAssistant")
    /// Posted when the user calls Steve to appear on the macOS desktop.
    static let steveCallCompanion = Notification.Name("com.steve.assistant.callCompanion")
    /// Posted after onboarding finishes so the macOS desktop companion can appear.
    static let steveOnboardingCompleted = Notification.Name("com.steve.assistant.onboardingCompleted")
    /// Posted by the `move_steve` tool; `userInfo["position"]` holds a
    /// `SteveCompanionPosition` raw value.
    static let steveMoveCompanion = Notification.Name("com.steve.assistant.moveCompanion")
    /// Posted by the `steve_action` tool; `userInfo["action"]` holds a
    /// `SteveCompanionAction` raw value.
    static let steveCompanionAction = Notification.Name("com.steve.assistant.companionAction")
    /// Posted by the `steve_look` tool; `userInfo["change"]` holds a
    /// `SteveCompanionAppearanceChange` raw value.
    static let steveCompanionAppearance = Notification.Name("com.steve.assistant.companionAppearance")
    /// Posted after Focus Mode changes; `userInfo["enabled"]` holds a Bool.
    static let steveFocusModeChanged = Notification.Name("com.steve.assistant.focusModeChanged")
    /// Posted by the `timer` tool when a timer or alarm fires. `userInfo`
    /// holds `"id"`, `"kind"` (timer or alarm), and `"label"` strings.
    static let steveTimerFired = Notification.Name("com.steve.assistant.timerFired")
    /// Posted when Switch Control activation is requested on the currently scanned element.
    static let switchControlActivate = Notification.Name("com.steve.assistant.switchControlActivate")
}

/// Lightweight shared state between the app, widgets, controls, and App Intents.
/// Uses the App Group when available and falls back to standard defaults.
public enum SteveSharedStorage {
    public static let appGroupID = "group.com.steve.assistant.shared"
    private static let pendingPromptKey = "steve.pendingPrompt"
    private static let startListeningKey = "steve.startListeningRequested"
    private static let askScheme = "steve"
    private static let widgetShowLastReplyKey = "steve.widget.showLastReply"
    private static let widgetShowTimerKey = "steve.widget.showTimer"
    private static let widgetShowWeatherKey = "steve.widget.showWeather"

    /// True when the app runs under UI-test launch arguments (DEBUG builds only).
    /// UI tests use an isolated defaults suite so they never touch real shared
    /// requests, widget snapshots, or queued Share Sheet items.
    static var isUITestMode: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "steve.uiTestMode")
        #else
        false
        #endif
    }

    public static func sharedDefaults() -> UserDefaults {
        if isUITestMode {
            return UserDefaults(suiteName: "steve.uitest.shared") ?? .standard
        }
        return UserDefaults(suiteName: appGroupID) ?? .standard
    }

    public static func enqueuePrompt(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let defaults = sharedDefaults()
        defaults.set(trimmed, forKey: pendingPromptKey)
        defaults.synchronize()
    }

    public static func consumePendingPrompt() -> String? {
        let defaults = sharedDefaults()
        guard let text = defaults.string(forKey: pendingPromptKey), !text.isEmpty else {
            return nil
        }
        defaults.removeObject(forKey: pendingPromptKey)
        defaults.synchronize()
        return text
    }

    public static func requestStartListening() {
        let defaults = sharedDefaults()
        defaults.set(true, forKey: startListeningKey)
        defaults.synchronize()
    }

    public static func consumeStartListeningRequest() -> Bool {
        let defaults = sharedDefaults()
        let requested = defaults.bool(forKey: startListeningKey)
        if requested {
            defaults.removeObject(forKey: startListeningKey)
            defaults.synchronize()
        }
        return requested
    }

    /// `steve://ask?q=...` deep link used by widgets, Shortcuts, and Siri.
    public static func askURL(for prompt: String) -> URL? {
        var components = URLComponents()
        components.scheme = askScheme
        components.host = "ask"
        components.queryItems = [URLQueryItem(name: "q", value: prompt)]
        return components.url
    }

    /// `steve://open` deep link that opens Steve ready to listen.
    public static func openURL() -> URL? {
        URL(string: "\(askScheme)://open")
    }

    /// Extracts a prompt from a `steve://ask?q=...` URL.
    public static func prompt(from url: URL) -> String? {
        guard url.scheme == askScheme, url.host == "ask" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let value = components?.queryItems?.first(where: { $0.name == "q" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    /// True when the URL asks Steve to open and start listening.
    public static func isOpenRequest(_ url: URL) -> Bool {
        url.scheme == askScheme && url.host == "open"
    }
}

public extension SteveSharedStorage {
    private static let ingestKey = "steve.ingest.queue.v1"
    private static let maxIngestItems = 10

    // MARK: - Share inbox

    /// Adds an item to the shared inbox. Upserts if the same item is queued twice.
    static func enqueueIngest(_ item: SharedIngestItem) {
        var queue = pendingIngestItems()
        queue.removeAll { $0.id == item.id }
        queue.append(item)
        if queue.count > maxIngestItems {
            queue = Array(queue.suffix(maxIngestItems))
        }
        writeIngestQueue(queue)
    }

    static func pendingIngestItems() -> [SharedIngestItem] {
        let defaults = sharedDefaults()
        guard let data = defaults.data(forKey: ingestKey),
              let items = try? JSONDecoder().decode([SharedIngestItem].self, from: data) else {
            return []
        }
        return items
    }

    /// Removes and returns the oldest queued item.
    static func consumePendingIngest() -> SharedIngestItem? {
        var queue = pendingIngestItems()
        guard !queue.isEmpty else { return nil }
        let item = queue.removeFirst()
        writeIngestQueue(queue)
        return item
    }

    static func clearPendingIngest() {
        writeIngestQueue([])
    }

    private static func writeIngestQueue(_ items: [SharedIngestItem]) {
        let defaults = sharedDefaults()
        if items.isEmpty {
            defaults.removeObject(forKey: ingestKey)
        } else if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: ingestKey)
        }
        defaults.synchronize()
    }

    /// Parses `steve://share?text=...&url=...` links.
    static func ingestItem(from url: URL) -> SharedIngestItem? {
        guard url.scheme == "steve", url.host == "share" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let text = components?.queryItems?.first(where: { $0.name == "text" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let link = components?.queryItems?.first(where: { $0.name == "url" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, !text.isEmpty {
            return SharedIngestItem(kind: .text, text: text, source: "deeplink")
        }
        if let link, !link.isEmpty {
            return SharedIngestItem(kind: .link, urlString: link, source: "deeplink")
        }
        return nil
    }

    // MARK: - Widget configuration

    static var widgetShowLastReply: Bool {
        get { sharedDefaults().bool(forKey: widgetShowLastReplyKey) }
        set { sharedDefaults().set(newValue, forKey: widgetShowLastReplyKey) }
    }

    static var widgetShowTimer: Bool {
        get { sharedDefaults().bool(forKey: widgetShowTimerKey) }
        set { sharedDefaults().set(newValue, forKey: widgetShowTimerKey) }
    }

    static var widgetShowWeather: Bool {
        get { sharedDefaults().bool(forKey: widgetShowWeatherKey) }
        set { sharedDefaults().set(newValue, forKey: widgetShowWeatherKey) }
    }

    /// Copies image data (from an App Intent or clipboard) into the shared
    /// container and returns its path. Uses a temp directory fallback when the
    /// App Group container is unavailable.
    static func storeSharedImageData(_ data: Data, fileName: String, fileExtension: String = "jpg") -> String? {
        guard !data.isEmpty else { return nil }
        let safeStem = fileName
            .replacingOccurrences(of: #"[^A-Za-z0-9._-]"#, with: "_", options: .regularExpression)
        let cleanedStem = safeStem.isEmpty ? "shared" : String(safeStem.prefix(48))
        let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("SteveSharedIngest", isDirectory: true)
        var directories: [URL] = []
        if !SteveSharedStorage.isUITestMode,
           let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            directories.append(group.appendingPathComponent("SharedIngest", isDirectory: true))
        }
        directories.append(tempDirectory)
        for baseDirectory in directories {
            do {
                try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
                let destination = baseDirectory.appendingPathComponent("\(UUID().uuidString)-\(cleanedStem).\(fileExtension)")
                try data.write(to: destination, options: .atomic)
                return destination.path
            } catch {
                continue
            }
        }
        return nil
    }

    // MARK: - Widget snapshot

    static func updateWidgetSnapshot(
        primary: String? = nil,
        accent: String? = nil,
        prompt: String? = nil,
        lastReply: String? = nil,
        nextTimer: String? = nil,
        weather: String? = nil
    ) {
        let defaults = sharedDefaults()
        func set(_ value: String?, _ key: String) {
            guard let value else { return }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(trimmed, forKey: key)
        }
        set(primary, WidgetSnapshotKeys.primary)
        set(accent, WidgetSnapshotKeys.accent)
        set(prompt, WidgetSnapshotKeys.prompt)
        set(lastReply, WidgetSnapshotKeys.lastReply)
        set(nextTimer, WidgetSnapshotKeys.nextTimer)
        set(weather, WidgetSnapshotKeys.weather)
        defaults.set(Date().timeIntervalSince1970, forKey: WidgetSnapshotKeys.updatedAt)
        defaults.synchronize()
    }

    static func widgetSnapshot() -> (primary: String?, accent: String?, prompt: String?, lastReply: String?, nextTimer: String?, weather: String?) {
        let defaults = sharedDefaults()
        return (
            defaults.string(forKey: WidgetSnapshotKeys.primary),
            defaults.string(forKey: WidgetSnapshotKeys.accent),
            defaults.string(forKey: WidgetSnapshotKeys.prompt),
            defaults.string(forKey: WidgetSnapshotKeys.lastReply),
            defaults.string(forKey: WidgetSnapshotKeys.nextTimer),
            defaults.string(forKey: WidgetSnapshotKeys.weather)
        )
    }
}

/// Public keys used by the app and the widget extension. The widget reads these
/// values from the shared App Group defaults.
public enum WidgetSnapshotKeys {
    public static let primary = "steve.widget.primary"
    public static let accent = "steve.widget.accent"
    public static let prompt = "steve.widget.prompt"
    public static let lastReply = "steve.widget.lastReply"
    public static let nextTimer = "steve.widget.nextTimer"
    public static let weather = "steve.widget.weather"
    public static let updatedAt = "steve.widget.updatedAt"
}
