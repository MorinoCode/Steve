import Foundation
import Testing
@testable import SteveCore

@Suite("Conversation memory and preferences")
struct ConversationMemoryTests {
    @Test("Summarizer builds title, summary, highlights, and ignores tool messages")
    func summarizer() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let messages: [ChatMessage] = [
            .user("My name is Sara"),
            .assistant("Nice to meet you, Sara."),
            .tool("ignored tool result", callID: "1", name: "notes_tasks"),
            .user("I like green tea"),
            .assistant("Green tea is great."),
        ]
        let summary = try #require(
            ConversationSummarizer.summarize(
                messages: messages,
                id: UUID(),
                createdAt: start,
                updatedAt: start.addingTimeInterval(60)
            )
        )
        #expect(summary.title == "My name is Sara")
        #expect(summary.messageCount == 4)
        #expect(summary.summary.contains("User: My name is Sara"))
        #expect(summary.summary.contains("Steve: Nice to meet you, Sara."))
        #expect(summary.summary.contains("green tea"))
        #expect(summary.highlights == ["My name is Sara", "I like green tea"])
        #expect(!summary.summary.contains("ignored tool result"))
        #expect(ConversationSummarizer.summarize(messages: []) == nil)
        #expect(ConversationSummarizer.summarize(messages: [.tool("x", callID: "1", name: "x")]) == nil)
    }

    @Test("Summarizer handles Persian messages and explicit titles")
    func persianSummary() throws {
        let messages: [ChatMessage] = [
            .user("اسمم ساراست"),
            .assistant("خوشحالم سارا."),
            .user("چای دوست دارم"),
        ]
        let summary = try #require(ConversationSummarizer.summarize(messages: messages, title: "گفتگو"))
        #expect(summary.title == "گفتگو")
        #expect(summary.highlights.contains("چای دوست دارم"))
        #expect(summary.summary.contains("چای دوست دارم"))
        #expect(summary.messageCount == 3)
    }

    @Test("MemoryStore adds facts with dedupe and deletes or clears them")
    func memoryStore() throws {
        let store = MemoryStore(inMemory: true)
        #expect(store.loadFacts().isEmpty)
        let first = try #require(store.addFact("The user likes green tea."))
        #expect(first.inserted)
        #expect(store.addFact("the user likes green tea.")?.inserted == false)
        #expect(store.addFact("   ") == nil)
        #expect(store.loadFacts().count == 1)
        let second = try #require(store.addFact("The user's name is Sara."))
        #expect(store.loadFacts().count == 2)
        #expect(store.addFacts(["The user likes green tea.", "The user lives in Tehran."]) == 1)
        let removed = try #require(store.deleteFact(id: second.fact.id))
        #expect(removed.text == "The user's name is Sara.")
        #expect(store.loadFacts().map(\.text) == ["The user likes green tea.", "The user lives in Tehran."])
        #expect(store.loadFacts().first?.id == first.fact.id)
        #expect(store.clearFacts() == 2)
        #expect(store.loadFacts().isEmpty)
    }

    @Test("MemoryStore persists facts and conversation summaries in an isolated suite")
    func persistentStore() throws {
        let suite = "steve.core.tests.memory.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = MemoryStore(suiteName: suite)
        first.addFact("The user likes tea.")
        let conversationID = UUID()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let summary = ConversationSummary(
            id: conversationID,
            title: "Trip",
            summary: "User: plan a trip to Rome",
            highlights: ["plan a trip to Rome"],
            messageCount: 2,
            createdAt: start,
            updatedAt: start
        )
        first.upsertConversationSummary(summary)

        let second = MemoryStore(suiteName: suite)
        #expect(second.loadFacts().map(\.text) == ["The user likes tea."])
        #expect(second.loadConversationSummaries().map(\.id) == [conversationID])

        let updated = ConversationSummary(
            id: conversationID,
            title: "Trip",
            summary: "Updated summary",
            highlights: ["plan a trip to Rome"],
            messageCount: 4,
            createdAt: start,
            updatedAt: start.addingTimeInterval(30)
        )
        second.upsertConversationSummary(updated)
        #expect(second.loadConversationSummaries().count == 1)
        #expect(second.loadConversationSummaries().first?.summary == "Updated summary")
        #expect(second.deleteConversationSummary(id: conversationID))
        #expect(!second.deleteConversationSummary(id: conversationID))
        #expect(second.clearConversationSummaries() == 0)
    }

    @Test("Recall search matches facts and conversation highlights")
    func recallSearch() {
        let fact = MemoryFact(text: "The user likes green tea.", createdAt: Date(timeIntervalSince1970: 100))
        let nameFact = MemoryFact(text: "The user's name is Sara.", createdAt: Date(timeIntervalSince1970: 200))
        let summary = ConversationSummary(
            title: "Trip to Rome",
            summary: "User: I booked a flight to Rome | Steve: Have a great trip.",
            highlights: ["I booked a flight to Rome"],
            messageCount: 2,
            createdAt: Date(timeIntervalSince1970: 300),
            updatedAt: Date(timeIntervalSince1970: 300)
        )

        let teaHits = MemoryRecall.search(
            query: "remember when I said I like green tea",
            facts: [fact, nameFact],
            conversations: [summary]
        )
        #expect(teaHits.contains { $0.source == .fact && $0.text.contains("green tea") })

        let romeHits = MemoryRecall.search(query: "Rome", facts: [fact, nameFact], conversations: [summary])
        #expect(romeHits.first?.source == .conversation)
        #expect(romeHits.first?.title == "Trip to Rome")
        #expect(romeHits.first?.text == "I booked a flight to Rome")
        #expect(MemoryRecall.search(query: "zebra", facts: [fact], conversations: [summary]).isEmpty)
        #expect(MemoryRecall.search(query: "the about", facts: [fact], conversations: [summary]).isEmpty)

        #expect(MemoryRecall.matches("The user likes green tea.", query: "I like tea"))
        #expect(!MemoryRecall.matches("The user likes green tea.", query: "coffee"))
        #expect(!MemoryRecall.tokenize("what did I say about it").contains("what"))
        #expect(MemoryRecall.tokenize("یادت هست که گفتم چای دوست دارم").contains("چای"))
    }

    @Test("Preferences store persists reply length and continuous mode")
    func preferencesStore() {
        let store = AssistantPreferencesStore(inMemory: true)
        #expect(store.loadReplyLength() == .normal)
        #expect(store.loadContinueConversation())
        store.saveReplyLength(.short)
        store.saveContinueConversation(false)
        #expect(store.loadReplyLength() == .short)
        #expect(!store.loadContinueConversation())
        store.saveReplyLength(.detailed)
        store.saveContinueConversation(true)
        #expect(store.loadReplyLength() == .detailed)
        #expect(store.loadContinueConversation())

        let suite = "steve.core.tests.prefs.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = AssistantPreferencesStore(suiteName: suite)
        first.saveReplyLength(.short)
        first.saveContinueConversation(false)
        let second = AssistantPreferencesStore(suiteName: suite)
        #expect(second.loadReplyLength() == .short)
        #expect(!second.loadContinueConversation())
    }

    @Test("Reply length provides prompt instructions and configuration stores it")
    func replyLengthInstructions() {
        #expect(ReplyLength.short.englishInstruction.contains("SHORT"))
        #expect(ReplyLength.detailed.englishInstruction.contains("DETAILED"))
        #expect(ReplyLength.normal.englishInstruction.isEmpty)
        #expect(ReplyLength.short.persianInstruction.contains("کوتاه"))
        #expect(ReplyLength.detailed.persianInstruction.contains("کامل"))
        #expect(ReplyLength.normal.persianInstruction.isEmpty)
        #expect(ReplyLength.allCases.map(\.rawValue) == ["short", "normal", "detailed"])

        let configuration = ConversationConfiguration(replyLength: .detailed)
        #expect(configuration.replyLength == .detailed)
        #expect(ConversationConfiguration.default.replyLength == .normal)
    }
}
