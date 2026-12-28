import Foundation

/// User-defined quick-reply templates shown in the Assistant chat input area,
/// so common requests can be sent with one tap instead of typing.
public final class QuickRepliesStore: @unchecked Sendable {
    public static let shared = QuickRepliesStore()

    private static let repliesKey = "steve.quickReplies.v1"

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var memoryReplies: [QuickReply] = []

    public init(suiteName: String? = nil, inMemory: Bool = false) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
    }

    /// All saved quick replies, newest first.
    public var allReplies: [QuickReply] {
        lock.lock()
        defer { lock.unlock() }
        return readRepliesLocked()
    }

    /// Adds a new quick reply. Returns nil if the prompt is empty or a duplicate.
    @discardableResult
    public func addReply(title: String, prompt: String) -> QuickReply? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !trimmedPrompt.isEmpty else { return nil }
        guard !readRepliesLocked().contains(where: { $0.title.lowercased() == trimmedTitle.lowercased() }) else { return nil }

        let reply = QuickReply(title: trimmedTitle, prompt: trimmedPrompt)
        lock.lock()
        var replies = readRepliesLocked()
        replies.insert(reply, at: 0)
        writeRepliesLocked(replies)
        lock.unlock()
        postChanged()
        return reply
    }

    /// Deletes a quick reply by ID.
    @discardableResult
    public func deleteReply(id: UUID) -> Bool {
        lock.lock()
        var replies = readRepliesLocked()
        guard let index = replies.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        replies.remove(at: index)
        writeRepliesLocked(replies)
        lock.unlock()
        postChanged()
        return true
    }

    /// Updates an existing quick reply.
    @discardableResult
    public func updateReply(id: UUID, title: String, prompt: String) -> QuickReply? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !trimmedPrompt.isEmpty else { return nil }

        lock.lock()
        var replies = readRepliesLocked()
        guard let index = replies.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        replies[index] = QuickReply(id: id, title: trimmedTitle, prompt: trimmedPrompt)
        writeRepliesLocked(replies)
        lock.unlock()
        postChanged()
        return replies[index]
    }

    // MARK: - Private

    private func readRepliesLocked() -> [QuickReply] {
        guard let defaults else { return memoryReplies }
        guard let data = defaults.data(forKey: repliesKey),
              let replies = try? JSONDecoder().decode([QuickReply].self, from: data) else {
            return memoryReplies
        }
        return replies
    }

    private func writeRepliesLocked(_ replies: [QuickReply]) {
        guard let defaults else {
            memoryReplies = replies
            return
        }
        if let data = try? JSONEncoder().encode(replies) {
            defaults.set(data, forKey: repliesKey)
        }
    }

    private func postChanged() {
        NotificationCenter.default.post(name: .steveQuickRepliesChanged, object: nil)
    }
}

/// One user-defined quick-reply template.
public struct QuickReply: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var prompt: String

    public init(id: UUID = UUID(), title: String, prompt: String) {
        self.id = id
        self.title = title
        self.prompt = prompt
    }
}

public extension Notification.Name {
    /// Posted when quick replies are added, updated, or deleted.
    static let steveQuickRepliesChanged = Notification.Name("com.steve.assistant.quickRepliesChanged")
}
