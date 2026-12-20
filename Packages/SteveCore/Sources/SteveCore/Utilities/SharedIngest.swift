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
