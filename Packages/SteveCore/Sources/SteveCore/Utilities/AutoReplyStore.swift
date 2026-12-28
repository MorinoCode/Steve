import Foundation

/// A calendar event that Steve detected and drafted an auto-reply for.
/// The user can review and approve the reply before it's sent.
public struct CalendarAutoReply: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var eventTitle: String
    public var eventStart: Date
    public var eventEnd: Date
    public var eventLocation: String?
    public var eventNotes: String?
    public var draftedReply: String
    public var status: AutoReplyStatus
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        eventTitle: String,
        eventStart: Date,
        eventEnd: Date,
        eventLocation: String? = nil,
        eventNotes: String? = nil,
        draftedReply: String,
        status: AutoReplyStatus = .pending,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.eventTitle = eventTitle
        self.eventStart = eventStart
        self.eventEnd = eventEnd
        self.eventLocation = eventLocation
        self.eventNotes = eventNotes
        self.draftedReply = draftedReply
        self.status = status
        self.createdAt = createdAt
    }
}

/// Status of a calendar auto-reply.
public enum AutoReplyStatus: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case pending
    case approved
    case denied

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pending: return "Pending"
        case .approved: return "Approved"
        case .denied: return "Denied"
        }
    }
}

/// Local storage for calendar auto-replies. Pending replies await user approval
/// before Steve sends them.
public final class AutoReplyStore: @unchecked Sendable {
    public static let shared = AutoReplyStore()

    private static let repliesKey = "steve.calendarAutoReplies.v1"
    private static let maxReplies = 100

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var memoryReplies: [CalendarAutoReply] = []

    public init(suiteName: String? = nil, inMemory: Bool = false) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
    }

    /// All auto-replies, newest first.
    public var allReplies: [CalendarAutoReply] {
        lock.lock()
        defer { lock.unlock() }
        return readRepliesLocked().sorted { $0.createdAt > $1.createdAt }
    }

    /// Pending auto-replies awaiting approval.
    public var pendingReplies: [CalendarAutoReply] {
        lock.lock()
        defer { lock.unlock() }
        return readRepliesLocked()
            .filter { $0.status == .pending }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Adds a new auto-reply draft.
    @discardableResult
    public func addReply(
        eventTitle: String,
        eventStart: Date,
        eventEnd: Date,
        eventLocation: String?,
        eventNotes: String?,
        draftedReply: String
    ) -> CalendarAutoReply? {
        let reply = CalendarAutoReply(
            eventTitle: eventTitle,
            eventStart: eventStart,
            eventEnd: eventEnd,
            eventLocation: eventLocation,
            eventNotes: eventNotes,
            draftedReply: draftedReply
        )
        lock.lock()
        var replies = readRepliesLocked()
        replies.append(reply)
        trimLocked(&replies)
        writeRepliesLocked(replies)
        lock.unlock()
        postChanged()
        return reply
    }

    /// Approves a pending auto-reply by ID.
    @discardableResult
    public func approveReply(id: UUID) -> CalendarAutoReply? {
        lock.lock()
        var replies = readRepliesLocked()
        guard let index = replies.firstIndex(where: { $0.id == id && $0.status == .pending }) else {
            lock.unlock()
            return nil
        }
        replies[index].status = .approved
        writeRepliesLocked(replies)
        lock.unlock()
        postChanged()
        return replies[index]
    }

    /// Denies a pending auto-reply by ID.
    @discardableResult
    public func denyReply(id: UUID) -> CalendarAutoReply? {
        lock.lock()
        var replies = readRepliesLocked()
        guard let index = replies.firstIndex(where: { $0.id == id && $0.status == .pending }) else {
            lock.unlock()
            return nil
        }
        replies[index].status = .denied
        writeRepliesLocked(replies)
        lock.unlock()
        postChanged()
        return replies[index]
    }

    /// Removes an auto-reply by ID.
    @discardableResult
    public func removeReply(id: UUID) -> Bool {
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

    /// Deletes all auto-replies and returns how many were removed.
    @discardableResult
    public func deleteAll() -> Int {
        lock.lock()
        let count = readRepliesLocked().count
        guard count > 0 else {
            lock.unlock()
            return 0
        }
        writeRepliesLocked([])
        lock.unlock()
        postChanged()
        return count
    }

    // MARK: - Private

    private func readRepliesLocked() -> [CalendarAutoReply] {
        guard let defaults else { return memoryReplies }
        guard let data = defaults.data(forKey: repliesKey),
              let replies = try? JSONDecoder().decode([CalendarAutoReply].self, from: data) else {
            return memoryReplies
        }
        return replies
    }

    private func writeRepliesLocked(_ replies: [CalendarAutoReply]) {
        guard let defaults else {
            memoryReplies = replies
            return
        }
        if let data = try? JSONEncoder().encode(replies) {
            defaults.set(data, forKey: repliesKey)
        }
    }

    private func trimLocked(_ replies: inout [CalendarAutoReply]) {
        guard replies.count > Self.maxReplies else { return }
        replies = Array(replies.prefix(Self.maxReplies))
    }

    private func postChanged() {
        NotificationCenter.default.post(name: .steveAutoReplyStoreChanged, object: nil)
    }
}

public extension Notification.Name {
    /// Posted when calendar auto-replies are added, approved, denied, or removed.
    static let steveAutoReplyStoreChanged = Notification.Name("com.steve.assistant.autoReplyStoreChanged")
}
