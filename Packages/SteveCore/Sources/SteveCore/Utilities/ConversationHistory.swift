import Foundation

/// One saved conversation shown in the History browser. The full transcript is
/// kept so the user can resume an old conversation instead of only seeing the
/// short memory summary.
public struct ConversationHistoryItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var preview: String
    public var messages: [ChatMessage]
    public var createdAt: Date
    public var updatedAt: Date
    /// Auto-inferred topic tags (for example "weather", "calendar").
    public var topics: [String]

    public init(
        id: UUID,
        title: String,
        preview: String,
        messages: [ChatMessage],
        createdAt: Date,
        updatedAt: Date,
        topics: [String] = []
    ) {
        self.id = id
        self.title = title
        self.preview = preview
        self.messages = messages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.topics = topics
    }

    public var messageCount: Int {
        messages.filter { $0.role == .user || $0.role == .assistant }.count
    }

    public var firstUserMessage: String? {
        messages.first(where: { $0.role == .user })?.content
    }

    public var lastAssistantMessage: String? {
        messages.last(where: { $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.content
    }
}

/// Offline bilingual search over saved conversation transcripts.
public enum ConversationHistorySearch {
    public static func makeItem(
        id: UUID,
        title: String,
        messages: [ChatMessage],
        createdAt: Date,
        updatedAt: Date,
        topics: [String] = []
    ) -> ConversationHistoryItem {
        let visible = messages.filter { $0.role == .user || $0.role == .assistant }
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstUser = visible.first(where: { $0.role == .user })?.content ?? ""
        let resolvedTitle: String
        if !cleanedTitle.isEmpty, cleanedTitle != "Conversation" {
            resolvedTitle = String(cleanedTitle.prefix(80))
        } else {
            resolvedTitle = String((firstUser.isEmpty ? "Conversation" : firstUser).prefix(60))
        }
        let preview: String
        if let last = visible.last(where: { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            let role = last.role == .user ? "You" : "Steve"
            let clean = last.content
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            preview = "\(role): \(String(clean.prefix(140)))"
        } else {
            preview = "No messages"
        }
        return ConversationHistoryItem(
            id: id,
            title: resolvedTitle,
            preview: preview,
            messages: visible,
            createdAt: createdAt,
            updatedAt: updatedAt,
            topics: topics
        )
    }

    /// Ranked search across titles, user messages, and assistant replies.
    /// Every query term must match at least one normalized token, so a query
    /// finds the same conversation in English, Persian, or Finglish.
    public static func search(
        items: [ConversationHistoryItem],
        query: String,
        limit: Int = 50
    ) -> [ConversationHistoryItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = items.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.createdAt > rhs.createdAt
        }
        guard !trimmed.isEmpty else { return Array(sorted.prefix(max(0, limit))) }
        let tokens = MemoryRecall.tokenize(trimmed)
        let needle = MemoryRecall.normalize(trimmed)
        guard !tokens.isEmpty || !needle.isEmpty else { return [] }

        var ranked: [(score: Int, item: ConversationHistoryItem)] = []
        for item in items {
            let title = MemoryRecall.normalize(item.title)
            let body = MemoryRecall.normalize(
                ([item.preview] + item.messages.map(\.content)).joined(separator: " ")
            )
            var score = 0
            if !needle.isEmpty, title.contains(needle) { score += 5 }
            if !needle.isEmpty, body.contains(needle) { score += 3 }
            if !tokens.isEmpty {
                let matchedTitle = tokens.filter { title.contains($0) }.count
                let matchedBody = tokens.filter { body.contains($0) }.count
                guard matchedBody == tokens.count else { continue }
                score += matchedBody * 2 + matchedTitle * 3
            } else if score == 0 {
                continue
            }
            ranked.append((score, item))
        }
        return ranked
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.item.updatedAt != rhs.item.updatedAt { return lhs.item.updatedAt > rhs.item.updatedAt }
                return lhs.item.createdAt > rhs.item.createdAt
            }
            .prefix(max(0, limit))
            .map(\.item)
    }

    /// Short normalized snippet around the first matching term, for search results.
    public static func matchingSnippet(for item: ConversationHistoryItem, query: String, maxLength: Int = 120) -> String? {
        let tokens = MemoryRecall.tokenize(query)
        let needle = MemoryRecall.normalize(query)
        guard !tokens.isEmpty || !needle.isEmpty else { return nil }
        for message in item.messages {
            let clean = message.content
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = MemoryRecall.normalize(clean)
            let matches = tokens.contains { normalized.contains($0) } || (!needle.isEmpty && normalized.contains(needle))
            if matches {
                let role = message.role == .user ? "You" : "Steve"
                let limit = max(20, maxLength)
                return "\(role): \(clean.count > limit ? String(clean.prefix(limit)) + "…" : clean)"
            }
        }
        return nil
    }
}
