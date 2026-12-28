import Foundation

/// One chunk of user-supplied knowledge stored on this device. Steve can answer
/// questions from these chunks without sending them anywhere.
public struct KnowledgeBaseItem: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var source: String        // "file" or "text"
    public var content: String
    public var createdAt: Date
    public var filePath: String?

    public init(
        id: UUID = UUID(),
        title: String,
        source: String = "text",
        content: String,
        createdAt: Date = Date(),
        filePath: String? = nil
    ) {
        self.id = id
        self.title = title
        self.source = source
        self.content = content
        self.createdAt = createdAt
        self.filePath = filePath
    }
}

/// Local, private knowledge base for Steve. Items stay on this device and are
/// searched with deterministic keyword matching — no embeddings, no network.
public final class KnowledgeBaseStore: @unchecked Sendable {
    public static let shared = KnowledgeBaseStore()

    private static let itemsKey = "steve.knowledgeBase.v1"
    private static let maxItems = 200
    private static let maxContentChars = 12_000

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var memoryItems: [KnowledgeBaseItem] = []

    public init(suiteName: String? = nil, inMemory: Bool = false) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
    }

    /// All stored items, newest first.
    public var allItems: [KnowledgeBaseItem] {
        lock.lock()
        defer { lock.unlock() }
        return readItemsLocked()
    }

    /// Adds a knowledge item. Returns nil when content is empty or a duplicate
    /// title already exists.
    @discardableResult
    public func addItem(
        title: String,
        source: String = "text",
        content: String,
        filePath: String? = nil
    ) -> KnowledgeBaseItem? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !trimmedContent.isEmpty else { return nil }

        let contentToStore = String(trimmedContent.prefix(Self.maxContentChars))
        let item = KnowledgeBaseItem(
            title: trimmedTitle,
            source: source,
            content: contentToStore,
            filePath: filePath
        )

        lock.lock()
        var items = readItemsLocked()
        guard !items.contains(where: { $0.title.lowercased() == trimmedTitle.lowercased() }) else {
            lock.unlock()
            return nil
        }
        items.insert(item, at: 0)
        trimLocked(&items)
        writeItemsLocked(items)
        lock.unlock()
        postChanged()
        return item
    }

    /// Removes an item by ID.
    @discardableResult
    public func removeItem(id: UUID) -> Bool {
        lock.lock()
        var items = readItemsLocked()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        items.remove(at: index)
        writeItemsLocked(items)
        lock.unlock()
        postChanged()
        return true
    }

    /// Removes all items and returns how many were deleted.
    @discardableResult
    public func removeAll() -> Int {
        lock.lock()
        let count = readItemsLocked().count
        guard count > 0 else {
            lock.unlock()
            return 0
        }
        writeItemsLocked([])
        lock.unlock()
        postChanged()
        return count
    }

    /// Keyword search. Returns up to `limit` items whose title or content
    /// contains any query token, ranked by how many tokens match.
    public func search(query: String, limit: Int = 8) -> [KnowledgeBaseItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tokens = MemoryRecall.tokenize(trimmed)
        guard !tokens.isEmpty else { return [] }

        lock.lock()
        let items = readItemsLocked()
        lock.unlock()

        var scored: [(score: Int, item: KnowledgeBaseItem)] = []
        for item in items {
            let haystack = MemoryRecall.normalize("\(item.title) \(item.content)")
            let matched = tokens.filter { haystack.contains($0) }.count
            guard matched > 0 else { continue }
            scored.append((matched, item))
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.item.createdAt != rhs.item.createdAt {
                    return lhs.item.createdAt > rhs.item.createdAt
                }
                return lhs.item.title < rhs.item.title
            }
            .prefix(max(0, limit))
            .map(\.item)
    }

    // MARK: - Private

    private func readItemsLocked() -> [KnowledgeBaseItem] {
        guard let defaults else { return memoryItems }
        guard let data = defaults.data(forKey: itemsKey),
              let items = try? JSONDecoder().decode([KnowledgeBaseItem].self, from: data) else {
            return memoryItems
        }
        return items
    }

    private func writeItemsLocked(_ items: [KnowledgeBaseItem]) {
        guard let defaults else {
            memoryItems = items
            return
        }
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: itemsKey)
        }
    }

    private func trimLocked(_ items: inout [KnowledgeBaseItem]) {
        guard items.count > Self.maxItems else { return }
        items = Array(items.prefix(Self.maxItems))
    }

    private func postChanged() {
        NotificationCenter.default.post(name: .steveKnowledgeBaseChanged, object: nil)
    }
}

public extension Notification.Name {
    /// Posted when knowledge base items are added or removed.
    static let steveKnowledgeBaseChanged = Notification.Name("com.steve.assistant.knowledgeBaseChanged")
}
