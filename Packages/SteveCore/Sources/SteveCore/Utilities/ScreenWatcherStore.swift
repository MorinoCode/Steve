import Foundation

/// A screen watcher: monitors the visible screen text and alerts when a
/// configured phrase appears. Watchers stay on this device.
public struct ScreenWatcher: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var text: String
    public var alertMessage: String
    public var isEnabled: Bool
    public var createdAt: Date
    public var lastTriggered: Date?

    public init(
        id: UUID = UUID(),
        text: String,
        alertMessage: String,
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        lastTriggered: Date? = nil
    ) {
        self.id = id
        self.text = text
        self.alertMessage = alertMessage
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.lastTriggered = lastTriggered
    }
}

/// Local storage for screen watchers.
public final class ScreenWatcherStore: @unchecked Sendable {
    public static let shared = ScreenWatcherStore()

    private static let watchersKey = "steve.screenWatchers.v1"
    private static let maxWatchers = 50

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var memoryWatchers: [ScreenWatcher] = []

    public init(suiteName: String? = nil, inMemory: Bool = false) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
    }

    /// All watchers, sorted by creation date.
    public var allWatchers: [ScreenWatcher] {
        lock.lock()
        defer { lock.unlock() }
        return readWatchersLocked().sorted { $0.createdAt > $1.createdAt }
    }

    /// Enabled watchers only.
    public var enabledWatchers: [ScreenWatcher] {
        lock.lock()
        defer { lock.unlock() }
        return readWatchersLocked().filter { $0.isEnabled }
    }

    /// Adds a new watcher.
    @discardableResult
    public func addWatcher(text: String, alertMessage: String) -> ScreenWatcher? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMessage = alertMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty, !trimmedMessage.isEmpty else { return nil }

        let watcher = ScreenWatcher(text: trimmedText, alertMessage: trimmedMessage)
        lock.lock()
        var watchers = readWatchersLocked()
        watchers.append(watcher)
        trimLocked(&watchers)
        writeWatchersLocked(watchers)
        lock.unlock()
        postChanged()
        return watcher
    }

    /// Removes a watcher by ID.
    @discardableResult
    public func removeWatcher(id: UUID) -> Bool {
        lock.lock()
        var watchers = readWatchersLocked()
        guard let index = watchers.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        watchers.remove(at: index)
        writeWatchersLocked(watchers)
        lock.unlock()
        postChanged()
        return true
    }

    /// Toggles a watcher's enabled state.
    @discardableResult
    public func toggleWatcher(id: UUID) -> Bool {
        lock.lock()
        var watchers = readWatchersLocked()
        guard let index = watchers.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        watchers[index].isEnabled.toggle()
        writeWatchersLocked(watchers)
        lock.unlock()
        postChanged()
        return true
    }

    /// Deletes all watchers and returns how many were removed.
    @discardableResult
    public func deleteAll() -> Int {
        lock.lock()
        let count = readWatchersLocked().count
        guard count > 0 else {
            lock.unlock()
            return 0
        }
        writeWatchersLocked([])
        lock.unlock()
        postChanged()
        return count
    }

    /// Finds watchers whose text matches the query (case-insensitive).
    public func findWatchers(matching query: String) -> [ScreenWatcher] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        return readWatchersLocked().filter { $0.text.lowercased().contains(needle) }
    }

    /// Marks a watcher as triggered at the given date.
    @discardableResult
    public func markTriggered(id: UUID, at date: Date = Date()) -> Bool {
        lock.lock()
        var watchers = readWatchersLocked()
        guard let index = watchers.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        watchers[index].lastTriggered = date
        writeWatchersLocked(watchers)
        lock.unlock()
        return true
    }

    // MARK: - Private

    private func readWatchersLocked() -> [ScreenWatcher] {
        guard let defaults else { return memoryWatchers }
        guard let data = defaults.data(forKey: watchersKey),
              let watchers = try? JSONDecoder().decode([ScreenWatcher].self, from: data) else {
            return memoryWatchers
        }
        return watchers
    }

    private func writeWatchersLocked(_ watchers: [ScreenWatcher]) {
        guard let defaults else {
            memoryWatchers = watchers
            return
        }
        if let data = try? JSONEncoder().encode(watchers) {
            defaults.set(data, forKey: watchersKey)
        }
    }

    private func trimLocked(_ watchers: inout [ScreenWatcher]) {
        guard watchers.count > Self.maxWatchers else { return }
        watchers = Array(watchers.prefix(Self.maxWatchers))
    }

    private func postChanged() {
        NotificationCenter.default.post(name: .steveScreenWatcherStoreChanged, object: nil)
    }
}

public extension Notification.Name {
    /// Posted when screen watchers are added, updated, or deleted.
    static let steveScreenWatcherStoreChanged = Notification.Name("com.steve.assistant.screenWatcherStoreChanged")
}
