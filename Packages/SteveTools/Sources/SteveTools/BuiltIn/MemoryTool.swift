import Foundation
import SteveCore

/// Long-term memory about the user and past conversations: save facts, recall
/// facts or past conversation summaries, list summaries, and forget facts.
public struct MemoryTool: SteveTool {
    public let id = "memory"
    public let name = "memory"
    public let description = "Save and recall long-term memory about the user and past conversations. Actions: remember (text; saves a fact about the user), update (query or id plus text; edits a saved fact), recall (optional query; searches saved facts and past conversation summaries, or lists everything when no query is given), list_conversations (lists summaries of past conversations), forget (query; deletes one saved fact matching the query). Use when the user asks you to remember something, asks what you remember about them or a topic, says 'remember when I said...', asks for a summary of past conversations, or asks you to forget or correct a saved fact."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["remember", "update", "recall", "list_conversations", "forget"]
                ),
                "text": .string("The fact to remember, the new text for update, or the text to search for when forgetting."),
                "query": .string("Optional search query for recall, update, or forget."),
                "id": .string("Optional saved fact id for update."),
            ],
            required: ["action"]
        )
    }

    private let store: MemoryStore

    public init(store: MemoryStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "remember":
            return remember(arguments)
        case "update":
            return update(arguments)
        case "recall":
            return recall(arguments)
        case "list_conversations":
            return listConversations()
        case "forget":
            return forget(arguments)
        default:
            return .failure("Unknown memory action '\(action)'. Use remember, update, recall, list_conversations, or forget.")
        }
    }

    private func remember(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let raw = arguments.optionalString("text")
            ?? arguments.optionalString("query")
            ?? arguments.optionalString("fact") else {
            return .failure("Tell me what to remember.")
        }
        guard raw.count <= 500 else {
            return .failure("That memory is too long. Keep memories under 500 characters.")
        }
        guard let normalized = MemoryExtractor.normalizedMemoryText(raw),
              let result = store.addFact(normalized) else {
            return .failure("Tell me what to remember.")
        }
        let count = store.loadFacts().count
        let content = result.inserted
            ? "Saved memory: \(result.fact.text)"
            : "That's already in memory: \(result.fact.text)"
        return .success(content, metadata: [
            "fact": result.fact.text,
            "inserted": result.inserted ? "true" : "false",
            "count": String(count),
        ])
    }

    private func update(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let raw = arguments.optionalString("text") ?? arguments.optionalString("new_text") ?? arguments.optionalString("fact") else {
            return .failure("Tell me the new text for this memory.")
        }
        guard raw.count <= 500 else {
            return .failure("That memory is too long. Keep memories under 500 characters.")
        }
        guard let normalized = MemoryExtractor.normalizedMemoryText(raw) else {
            return .failure("Tell me the new text for this memory.")
        }
        let facts = store.loadFacts()
        let target: MemoryFact?
        if let rawID = arguments.optionalString("id"), let id = UUID(uuidString: rawID) {
            target = facts.first { $0.id == id }
        } else if let query = arguments.optionalString("query") ?? arguments.optionalString("old_text") {
            let matches = facts.filter { MemoryRecall.matches($0.text, query: query) }
            if matches.count == 1 {
                target = matches[0]
            } else if matches.isEmpty {
                return .failure("I couldn't find a saved memory matching '\(query)'.")
            } else {
                return .failure("More than one saved memory matches '\(query)'. Say the full text or give the id.")
            }
        } else {
            return .failure("Tell me which memory to update, using a query or id.")
        }
        guard let target else {
            return .failure("I couldn't find that saved memory.")
        }
        guard let updated = store.updateFact(id: target.id, newText: normalized) else {
            if store.loadFacts().contains(where: { $0.id == target.id && MemoryStore.dedupeKey($0.text) == MemoryStore.dedupeKey(normalized) }) {
                return .success("That memory is already up to date: \(target.text)", metadata: [
                    "fact": target.text,
                    "updated": "false",
                    "count": String(store.loadFacts().count),
                ])
            }
            return .failure("That memory would duplicate another saved fact, or it could not be updated.")
        }
        return .success("Updated memory: \(updated.text)", metadata: [
            "fact": updated.text,
            "updated": "true",
            "id": updated.id.uuidString,
            "count": String(store.loadFacts().count),
        ])
    }

    private func recall(_ arguments: [String: SendableValue]) -> ToolOutput {
        let query = (arguments.optionalString("query") ?? arguments.optionalString("text") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let facts = store.loadFacts()
        let conversations = store.loadConversationSummaries()

        if query.isEmpty {
            guard !facts.isEmpty || !conversations.isEmpty else {
                return .success("I don't have any saved memories or past conversation summaries yet.", metadata: [
                    "count": "0",
                    "items": "",
                    "facts": "0",
                    "conversations": "0",
                ])
            }
            var contentLines: [String] = []
            var itemLines: [String] = []
            if !facts.isEmpty {
                contentLines.append("Saved memories:")
                for fact in facts {
                    contentLines.append("• \(fact.text)")
                    itemLines.append(fact.text)
                }
            }
            if !conversations.isEmpty {
                contentLines.append("Past conversations:")
                for conversation in conversations.prefix(5) {
                    contentLines.append("• \(conversation.title): \(conversation.summary)")
                    itemLines.append("\(conversation.title): \(conversation.summary)")
                }
            }
            return .success(contentLines.joined(separator: "\n"), metadata: [
                "count": String(facts.count + min(conversations.count, 5)),
                "items": itemLines.joined(separator: "\n"),
                "facts": String(facts.count),
                "conversations": String(conversations.count),
            ])
        }

        let hits = MemoryRecall.search(query: query, facts: facts, conversations: conversations)
        guard !hits.isEmpty else {
            return .success("I couldn't find anything about '\(query)' in memory.", metadata: [
                "count": "0",
                "items": "",
                "query": query,
                "facts": "0",
                "conversations": "0",
            ])
        }
        var contentLines: [String] = []
        var itemLines: [String] = []
        var factCount = 0
        var conversationCount = 0
        for hit in hits {
            switch hit.source {
            case .fact:
                contentLines.append("• \(hit.text)")
                itemLines.append(hit.text)
                factCount += 1
            case .conversation:
                contentLines.append("• Past conversation \"\(hit.title)\": \(hit.text)")
                itemLines.append("\(hit.title): \(hit.text)")
                conversationCount += 1
            }
        }
        return .success("From memory:\n" + contentLines.joined(separator: "\n"), metadata: [
            "count": String(hits.count),
            "items": itemLines.joined(separator: "\n"),
            "query": query,
            "facts": String(factCount),
            "conversations": String(conversationCount),
        ])
    }

    private func listConversations() -> ToolOutput {
        let conversations = store.loadConversationSummaries()
        guard !conversations.isEmpty else {
            return .success("No past conversation summaries yet.", metadata: [
                "count": "0",
                "items": "",
            ])
        }
        let itemLines = conversations.map { "\($0.title): \($0.summary)" }
        let contentLines = itemLines.map { "• \($0)" }
        return .success("Past conversations:\n" + contentLines.joined(separator: "\n"), metadata: [
            "count": String(conversations.count),
            "items": itemLines.joined(separator: "\n"),
        ])
    }

    private func forget(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let query = arguments.optionalString("query") ?? arguments.optionalString("text") else {
            return .failure("Tell me which memory to forget.")
        }
        let facts = store.loadFacts()
        let matches = facts.filter { MemoryRecall.matches($0.text, query: query) }
        guard !matches.isEmpty else {
            return .failure("I couldn't find a saved memory matching '\(query)'.")
        }
        let target: MemoryFact
        if matches.count == 1 {
            target = matches[0]
        } else {
            let needle = MemoryRecall.normalize(query)
            let exact = matches.filter { MemoryRecall.normalize($0.text) == needle }
            guard exact.count == 1, let only = exact.first else {
                return .failure("More than one saved memory matches '\(query)'. Say the full text.")
            }
            target = only
        }
        guard let removed = store.deleteFact(id: target.id) else {
            return .failure("I couldn't delete that memory.")
        }
        return .success("Forgot memory: \(removed.text)", metadata: [
            "removed": removed.text,
            "id": removed.id.uuidString,
            "count": String(store.loadFacts().count),
        ])
    }
}
