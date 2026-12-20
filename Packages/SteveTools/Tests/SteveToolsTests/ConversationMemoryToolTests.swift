import Foundation
import Testing
import SteveCore
@testable import SteveTools

@Suite("MemoryTool and ConversationPrefsTool")
struct MemoryAndPreferencesToolTests {
    @Test("Memory tool remembers, recalls, lists, and forgets facts")
    func memoryTool() async throws {
        let store = MemoryStore(inMemory: true)
        let tool = MemoryTool(store: store)

        let remembered = try await tool.execute(arguments: [
            "action": .string("remember"),
            "text": .string("I like green tea"),
        ])
        #expect(!remembered.isError)
        #expect(remembered.metadata["fact"] == "The user likes green tea.")
        #expect(remembered.metadata["inserted"] == "true")
        #expect(remembered.content == "Saved memory: The user likes green tea.")

        let duplicate = try await tool.execute(arguments: [
            "action": .string("remember"),
            "text": .string("remember that I like green tea"),
        ])
        #expect(!duplicate.isError)
        #expect(duplicate.metadata["inserted"] == "false")
        #expect(duplicate.content.hasPrefix("That's already in memory:"))
        #expect(store.loadFacts().count == 1)

        let second = try await tool.execute(arguments: [
            "action": .string("remember"),
            "text": .string("The user's name is Sara."),
        ])
        #expect(!second.isError)
        #expect(store.loadFacts().count == 2)

        let persian = try await tool.execute(arguments: [
            "action": .string("remember"),
            "text": .string("چای دوست دارم"),
        ])
        #expect(!persian.isError)
        #expect(persian.metadata["fact"] == "The user wants Steve to remember: چای دوست دارم.")
        #expect(store.loadFacts().count == 3)

        let recall = try await tool.execute(arguments: [
            "action": .string("recall"),
            "query": .string("green tea"),
        ])
        #expect(!recall.isError)
        #expect(recall.content.contains("The user likes green tea."))
        #expect(recall.metadata["count"] == "1")
        #expect(recall.metadata["items"] == "The user likes green tea.")

        let persianRecall = try await tool.execute(arguments: [
            "action": .string("recall"),
            "query": .string("چای"),
        ])
        #expect(!persianRecall.isError)
        #expect(persianRecall.content.contains("چای دوست دارم"))

        let missing = try await tool.execute(arguments: [
            "action": .string("recall"),
            "query": .string("zebra"),
        ])
        #expect(!missing.isError)
        #expect(missing.content.contains("couldn't find anything"))
        #expect(missing.metadata["count"] == "0")

        let all = try await tool.execute(arguments: ["action": .string("recall")])
        #expect(all.content.contains("Saved memories:"))
        #expect(all.content.contains("The user's name is Sara."))
        #expect(all.metadata["count"] == "3")

        let ambiguous = try await tool.execute(arguments: [
            "action": .string("forget"),
            "query": .string("The user"),
        ])
        #expect(ambiguous.isError)
        #expect(ambiguous.content.contains("More than one saved memory"))

        let forgotten = try await tool.execute(arguments: [
            "action": .string("forget"),
            "query": .string("green tea"),
        ])
        #expect(!forgotten.isError)
        #expect(forgotten.content == "Forgot memory: The user likes green tea.")
        #expect(forgotten.metadata["removed"] == "The user likes green tea.")
        #expect(store.loadFacts().count == 2)

        let missingForget = try await tool.execute(arguments: [
            "action": .string("forget"),
            "query": .string("green tea"),
        ])
        #expect(missingForget.isError)

        let emptyRemember = try await tool.execute(arguments: ["action": .string("remember")])
        #expect(emptyRemember.isError)
        let tooLong = try await tool.execute(arguments: [
            "action": .string("remember"),
            "text": .string(String(repeating: "x", count: 501)),
        ])
        #expect(tooLong.isError)
        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)
    }

    @Test("Memory tool lists and recalls past conversation summaries")
    func pastConversationSummaries() async throws {
        let store = MemoryStore(inMemory: true)
        let tool = MemoryTool(store: store)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let older = ConversationSummary(
            id: UUID(),
            title: "Trip to Rome",
            summary: "User: plan a trip to Rome | Steve: Book early.",
            highlights: ["I booked a flight to Rome"],
            messageCount: 4,
            createdAt: now,
            updatedAt: now
        )
        let newer = ConversationSummary(
            id: UUID(),
            title: "Green tea",
            summary: "User: I like green tea | Steve: Green tea is great.",
            highlights: ["I like green tea"],
            messageCount: 2,
            createdAt: now.addingTimeInterval(10),
            updatedAt: now.addingTimeInterval(20)
        )
        store.upsertConversationSummary(older)
        store.upsertConversationSummary(newer)

        let list = try await tool.execute(arguments: ["action": .string("list_conversations")])
        #expect(!list.isError)
        #expect(list.content.contains("Past conversations:"))
        #expect(list.metadata["count"] == "2")
        let items = (list.metadata["items"] ?? "").split(separator: "\n").map(String.init)
        #expect(items.count == 2)
        #expect(items.first?.contains("Green tea") == true)
        #expect(items.last?.contains("Trip to Rome") == true)

        let recall = try await tool.execute(arguments: [
            "action": .string("recall"),
            "query": .string("Rome"),
        ])
        #expect(!recall.isError)
        #expect(recall.content.contains("Past conversation \"Trip to Rome\""))
        #expect(recall.metadata["items"] == "Trip to Rome: I booked a flight to Rome")
        #expect(recall.metadata["conversations"] == "1")

        let all = try await tool.execute(arguments: ["action": .string("recall")])
        #expect(all.content.contains("Past conversations:"))
        #expect(all.metadata["conversations"] == "2")

        let emptyStore = MemoryStore(inMemory: true)
        let emptyTool = MemoryTool(store: emptyStore)
        let none = try await emptyTool.execute(arguments: ["action": .string("list_conversations")])
        #expect(!none.isError)
        #expect(none.content == "No past conversation summaries yet.")
        #expect(none.metadata["count"] == "0")
        let emptyRecall = try await emptyTool.execute(arguments: ["action": .string("recall")])
        #expect(!emptyRecall.isError)
        #expect(emptyRecall.content.contains("don't have any saved memories"))
    }

    @Test("Conversation preferences tool changes reply length and continuous listening")
    func conversationPrefsTool() async throws {
        let store = AssistantPreferencesStore(inMemory: true)
        let tool = ConversationPrefsTool(store: store)

        let initial = try await tool.execute(arguments: ["action": .string("get_settings")])
        #expect(!initial.isError)
        #expect(initial.metadata["replyLength"] == "normal")
        #expect(initial.metadata["continueConversation"] == "true")
        #expect(initial.content.contains("Reply length: normal"))
        #expect(initial.content.contains("Continuous conversation: on"))

        let short = try await tool.execute(arguments: [
            "action": .string("set_reply_length"),
            "length": .string("short"),
        ])
        #expect(!short.isError)
        #expect(short.content.contains("keep replies short"))
        #expect(short.metadata["length"] == "short")
        #expect(store.loadReplyLength() == .short)

        let detailed = try await tool.execute(arguments: [
            "action": .string("set_reply_length"),
            "length": .string("detailed"),
        ])
        #expect(!detailed.isError)
        #expect(detailed.content.contains("explain more"))
        #expect(detailed.metadata["replyLength"] == "detailed")
        #expect(store.loadReplyLength() == .detailed)

        let normal = try await tool.execute(arguments: [
            "action": .string("set_reply_length"),
            "length": .string("normal"),
        ])
        #expect(!normal.isError)
        #expect(store.loadReplyLength() == .normal)

        let badLength = try await tool.execute(arguments: [
            "action": .string("set_reply_length"),
            "length": .string("epic"),
        ])
        #expect(badLength.isError)
        let missingLength = try await tool.execute(arguments: ["action": .string("set_reply_length")])
        #expect(missingLength.isError)

        let off = try await tool.execute(arguments: [
            "action": .string("set_continuous_listening"),
            "enabled": .bool(false),
        ])
        #expect(!off.isError)
        #expect(off.content.contains("Continuous conversation is off"))
        #expect(off.metadata["enabled"] == "false")
        #expect(!store.loadContinueConversation())

        let on = try await tool.execute(arguments: [
            "action": .string("set_continuous_listening"),
            "enabled": .bool(true),
        ])
        #expect(!on.isError)
        #expect(on.content.contains("Continuous conversation is on"))
        #expect(on.metadata["continueConversation"] == "true")
        #expect(store.loadContinueConversation())

        let missingToggle = try await tool.execute(arguments: ["action": .string("set_continuous_listening")])
        #expect(missingToggle.isError)
        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)
    }
}
