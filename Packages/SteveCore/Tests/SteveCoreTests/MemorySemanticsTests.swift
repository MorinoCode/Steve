import Foundation
import Testing
@testable import SteveCore

@Suite("Automatic and semantic memory")
struct MemorySemanticsTests {
    private struct LegacyFact: Codable {
        let id: UUID
        let text: String
        let createdAt: Date
    }

    @Test("Legacy memory JSON without new fields still loads")
    func legacyDecode() throws {
        let suite = "steve.core.tests.legacy-memory.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let id = UUID()
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let legacy = [LegacyFact(id: id, text: "The user likes green tea.", createdAt: created)]
        defaults.set(try JSONEncoder().encode(legacy), forKey: "steve.memories")

        let store = MemoryStore(suiteName: suite)
        let loaded = try #require(store.loadFacts().first)
        #expect(loaded.id == id)
        #expect(loaded.text == "The user likes green tea.")
        #expect(loaded.createdAt == created)
        #expect(loaded.updatedAt == created)
        #expect(!loaded.isPinned)
        #expect(loaded.source == .explicit)
        #expect(loaded.confidence == 0.8)
    }

    @Test("MemoryStore edits, pins, and persists facts")
    func editAndPin() throws {
        let suite = "steve.core.tests.edit-memory.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = MemoryStore(suiteName: suite)
        let first = try #require(store.addFact("The user likes tea.", source: .automatic))
        let second = try #require(store.addFact("The user's name is Sara."))

        #expect(store.updateFact(id: UUID(), newText: "Nothing") == nil)
        #expect(store.updateFact(id: first.fact.id, newText: "   ") == nil)

        let updated = try #require(store.updateFact(id: first.fact.id, newText: "The user likes green tea."))
        #expect(updated.text == "The user likes green tea.")
        #expect(updated.id == first.fact.id)
        #expect(updated.updatedAt >= first.fact.updatedAt)

        // Editing to a normalized duplicate does not merge or corrupt data.
        let duplicate = store.updateFact(id: second.fact.id, newText: "the user likes green tea.")
        #expect(duplicate == nil)
        #expect(store.loadFacts().first { $0.id == second.fact.id }?.text == "The user's name is Sara.")

        // Editing to identical text is a safe no-op.
        let same = try #require(store.updateFact(id: first.fact.id, newText: "The user likes green tea."))
        #expect(same.id == first.fact.id)

        let pinned = try #require(store.setFactPinned(id: first.fact.id, pinned: true))
        #expect(pinned.isPinned)
        #expect(store.setFactPinned(id: UUID(), pinned: true) == nil)

        let reloaded = MemoryStore(suiteName: suite)
        let loaded = try #require(reloaded.loadFacts().first { $0.id == first.fact.id })
        #expect(loaded.text == "The user likes green tea.")
        #expect(loaded.isPinned)
        #expect(loaded.source == .automatic)
    }

    @Test("Merge imports dedupe normalized facts, keep newer edits and pins, and merge summaries")
    func mergeImport() throws {
        let store = MemoryStore(inMemory: true)
        let created = Date(timeIntervalSince1970: 1000)
        let existing = try #require(store.addFact("The user likes tea.", createdAt: created))

        // Case/punctuation-normalized duplicate with a different id is skipped.
        let duplicate = MemoryFact(
            text: "  the user likes tea  ",
            createdAt: created,
            updatedAt: created.addingTimeInterval(10),
            isPinned: true,
            source: .imported
        )
        #expect(store.mergeFacts([duplicate]) == 1)
        #expect(store.loadFacts().count == 1)
        #expect(store.loadFacts().first?.isPinned == true)

        // Newer edit for the same id replaces the text and preserves the pin.
        let newer = MemoryFact(
            id: existing.fact.id,
            text: "The user likes green tea.",
            createdAt: created,
            updatedAt: created.addingTimeInterval(50),
            isPinned: true,
            confidence: 0.95,
            source: .imported
        )
        #expect(store.importFacts([newer]) == 1)
        let merged = try #require(store.loadFacts().first)
        #expect(merged.text == "The user likes green tea.")
        #expect(merged.confidence == 0.95)
        #expect(merged.isPinned)

        // Older incoming edits never overwrite newer local text.
        let older = MemoryFact(
            id: existing.fact.id,
            text: "The user hates tea.",
            createdAt: created,
            updatedAt: created.addingTimeInterval(5)
        )
        #expect(store.mergeFacts([older]) == 0)
        #expect(store.loadFacts().first?.text == "The user likes green tea.")

        let newFact = MemoryFact(text: "The user lives in Tehran.", createdAt: created, source: .imported)
        #expect(store.mergeFacts([newFact, newFact]) == 1)
        #expect(store.loadFacts().count == 2)

        let conversationID = UUID()
        let oldSummary = ConversationSummary(
            id: conversationID,
            title: "Old title",
            summary: "Old summary",
            updatedAt: created
        )
        store.upsertConversationSummary(oldSummary)
        let newSummary = ConversationSummary(
            id: conversationID,
            title: "New title",
            summary: "New summary",
            updatedAt: created.addingTimeInterval(100)
        )
        let otherSummary = ConversationSummary(
            id: UUID(),
            title: "Another",
            summary: "Another summary",
            updatedAt: created.addingTimeInterval(200)
        )
        #expect(store.mergeConversationSummaries([newSummary, otherSummary, oldSummary]) == 2)
        let summaries = store.loadConversationSummaries()
        #expect(summaries.count == 2)
        #expect(summaries.first?.title == "Another")
        #expect(summaries.first { $0.id == conversationID }?.summary == "New summary")
    }

    @Test("Automatic extraction catches English habits, plans, decisions, and preferences")
    func englishExtraction() {
        #expect(MemoryExtractor.extract(from: "I usually drink coffee in the morning") == ["The user usually drinks coffee in the morning."])
        #expect(MemoryExtractor.extract(from: "I always drink tea after lunch") == ["The user always drinks tea after lunch."])
        #expect(MemoryExtractor.extract(from: "I never skip breakfast") == ["The user never skips breakfast."])
        #expect(MemoryExtractor.extract(from: "I don't eat meat") == ["The user does not eat meat."])
        #expect(MemoryExtractor.extract(from: "I'd rather work from home") == ["The user would rather work from home."])
        #expect(MemoryExtractor.extract(from: "I tend to forget names") == ["The user tends to forget names."])
        #expect(MemoryExtractor.extract(from: "I decided to study Spanish") == ["The user decided to study Spanish."])
        #expect(MemoryExtractor.extract(from: "I've decided that morning workouts work better") == ["The user decided that morning workouts work better."])
        #expect(MemoryExtractor.extract(from: "I plan to visit Japan next year") == ["The user plans to visit Japan next year."])
        #expect(MemoryExtractor.extract(from: "From now on I work from home") == ["The user works from home from now on."])
        #expect(MemoryExtractor.extract(from: "From now on, I don't drink coffee") == ["The user does not drink coffee from now on."])
        #expect(MemoryExtractor.extract(from: "I prefer tea to coffee") == ["The user prefers tea to coffee."])

        // Existing and explicit behavior must stay intact.
        #expect(MemoryExtractor.extract(from: "remember that I prefer dark mode") == ["The user prefers dark mode."])
        #expect(MemoryExtractor.extract(from: "I like green tea") == ["The user likes green tea."])
        #expect(MemoryExtractor.extract(from: "My name is Sara") == ["The user's name is Sara."])
        #expect(MemoryExtractor.normalizedMemoryText("چای دوست دارم") == "The user wants Steve to remember: چای دوست دارم.")
    }

    @Test("Automatic extraction handles Persian and Finglish preferences and decisions")
    func persianAndFinglishExtraction() {
        #expect(
            MemoryExtractor.extract(from: "من چای را به قهوه ترجیح می‌دهم")
                == ["کاربر چای را به قهوه ترجیح می‌دهد."]
        )
        #expect(
            MemoryExtractor.extract(from: "از این به بعد صبح‌ها می‌روم باشگاه")
                == ["کاربر از این به بعد صبح ها می‌رود باشگاه."]
        )
        #expect(
            MemoryExtractor.extract(from: "تصمیم گرفتم هر روز کتاب بخوانم")
                == ["کاربر تصمیم گرفت هر روز کتاب بخواند."]
        )
        #expect(
            MemoryExtractor.extract(from: "ترجیح میدم چای بخورم")
                == ["کاربر ترجیح می‌دهد چای بخورد."]
        )
        #expect(
            MemoryExtractor.extract(from: "man chai ro be ghahve tarjih midam")
                == ["The user prefers chai to ghahve."]
        )
        #expect(
            MemoryExtractor.extract(from: "tasmim gereftam ke farda beram")
                == ["The user decided that farda beram."]
        )
        #expect(
            MemoryExtractor.extract(from: "az in be bad man kamtar ghaza mikhoram")
                == ["The user's plan from now on: kamtar ghaza mikhoram."]
        )
        // The old explicit Persian fallback is preserved, but a bare statement
        // is not re-saved automatically without a subject or decision marker.
        #expect(MemoryExtractor.extract(from: "چای دوست دارم").isEmpty)
    }

    @Test("Extraction refuses questions, recall phrases, commands, and third-person text")
    func extractionGuards() {
        #expect(MemoryExtractor.extract(from: "What do I usually drink?").isEmpty)
        #expect(MemoryExtractor.extract(from: "I usually drink coffee?").isEmpty)
        #expect(MemoryExtractor.extract(from: "چی دوست دارم").isEmpty)
        #expect(MemoryExtractor.extract(from: "یادت هست گفتم چای دوست دارم").isEmpty)
        #expect(MemoryExtractor.extract(from: "remember when I said I like tea").isEmpty)
        #expect(MemoryExtractor.extract(from: "remember to call mom").isEmpty)
        #expect(MemoryExtractor.extract(from: "remind me to call mom").isEmpty)
        #expect(MemoryExtractor.extract(from: "The user likes green tea.").isEmpty)
        #expect(MemoryExtractor.extract(from: "Steve likes green tea.").isEmpty)
        #expect(MemoryExtractor.extract(from: "کاربر چای را به قهوه ترجیح می‌دهد.").isEmpty)
        #expect(MemoryExtractor.extract(from: "set a timer for 5 minutes").isEmpty)
    }

    @Test("Semantic recall finds related concepts, typos, and Persian queries")
    func semanticRecall() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let dental = MemoryFact(
            text: "The user has a dental checkup on Monday.",
            createdAt: now.addingTimeInterval(-86_400),
            updatedAt: now.addingTimeInterval(-86_400)
        )
        let physician = MemoryFact(
            text: "The user sees a physician every year.",
            createdAt: now.addingTimeInterval(-86_400),
            updatedAt: now.addingTimeInterval(-86_400)
        )
        let job = MemoryFact(
            text: "The user works as a software engineer.",
            createdAt: now.addingTimeInterval(-86_400),
            updatedAt: now.addingTimeInterval(-86_400)
        )
        let restaurant = MemoryFact(
            text: "The user likes the restaurant downtown.",
            createdAt: now.addingTimeInterval(-86_400),
            updatedAt: now.addingTimeInterval(-86_400)
        )
        let persianPreference = MemoryFact(
            text: "کاربر چای را به قهوه ترجیح می‌دهد.",
            createdAt: now.addingTimeInterval(-86_400),
            updatedAt: now.addingTimeInterval(-86_400)
        )
        let facts = [dental, physician, job, restaurant, persianPreference]

        let dentistHits = MemoryRecall.search(query: "dentist appointment", facts: facts, conversations: [], now: now)
        #expect(dentistHits.first?.text.contains("dental checkup") == true)

        let doctorHits = MemoryRecall.search(query: "did I see a doctor", facts: facts, conversations: [], now: now)
        #expect(doctorHits.contains { $0.text.contains("physician") })

        let jobHits = MemoryRecall.search(query: "what is my job", facts: facts, conversations: [], now: now)
        #expect(jobHits.first?.text.contains("software engineer") == true)

        let typoHits = MemoryRecall.search(query: "resturant recommendation", facts: facts, conversations: [], now: now)
        #expect(typoHits.contains { $0.text.contains("restaurant") })

        let persianHits = MemoryRecall.search(query: "ترجیح نوشیدنی", facts: facts, conversations: [], now: now)
        #expect(persianHits.contains { $0.text.contains("ترجیح می‌دهد") })

        // Unrelated queries and multi-token queries with only a weak overlap stay empty.
        #expect(MemoryRecall.search(query: "zebra", facts: facts, conversations: [], now: now).isEmpty)
        #expect(MemoryRecall.search(query: "I like tea", facts: [physician], conversations: [], now: now).isEmpty)

        // Facts and conversations both participate in semantic ranking.
        let conversation = ConversationSummary(
            title: "Dentist plan",
            summary: "User: I booked a dental visit for Monday.",
            highlights: ["I booked a dental visit for Monday"],
            updatedAt: now.addingTimeInterval(-3600)
        )
        let mixed = MemoryRecall.search(
            query: "dentist appointment",
            facts: [dental],
            conversations: [conversation],
            now: now
        )
        #expect(mixed.contains { $0.source == .conversation && $0.title == "Dentist plan" })
        #expect(mixed.contains { $0.source == .fact && $0.text.contains("dental checkup") })
    }

    @Test("Pinned and recent memories get ranking boosts and relevantContext is compact")
    func rankingAndContext() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pinned = MemoryFact(
            text: "The user likes jasmine tea.",
            createdAt: now.addingTimeInterval(-100 * 86_400),
            updatedAt: now.addingTimeInterval(-100 * 86_400),
            isPinned: true
        )
        let unpinned = MemoryFact(
            text: "The user likes black tea.",
            createdAt: now,
            updatedAt: now
        )
        let ranked = MemoryRecall.search(query: "like tea", facts: [unpinned, pinned], conversations: [], now: now)
        #expect(ranked.first?.text == "The user likes jasmine tea.")

        let older = MemoryFact(
            text: "The user drinks green tea.",
            createdAt: now.addingTimeInterval(-60 * 86_400),
            updatedAt: now.addingTimeInterval(-60 * 86_400)
        )
        let newer = MemoryFact(
            text: "The user drinks black tea.",
            createdAt: now,
            updatedAt: now
        )
        let recentRanked = MemoryRecall.search(query: "tea", facts: [older, newer], conversations: [], now: now)
        #expect(recentRanked.first?.text == "The user drinks black tea.")

        let conversation = ConversationSummary(
            title: "Tea shop",
            summary: "User: I bought jasmine tea at a shop.",
            highlights: ["I bought jasmine tea at a shop"],
            updatedAt: now.addingTimeInterval(-7200)
        )
        let context = try #require(
            MemoryRecall.relevantContext(
                query: "where did I buy tea",
                facts: [pinned, unpinned],
                conversations: [conversation],
                limit: 3,
                now: now
            )
        )
        #expect(context.contains("Relevant saved memory"))
        #expect(context.contains("jasmine tea"))
        #expect(context.contains("Past conversation \"Tea shop\""))
        #expect(MemoryRecall.relevantContext(query: "zebra", facts: [pinned], conversations: [], now: now) == nil)

        let pinnedContext = try #require(
            MemoryRecall.relevantContext(query: "", facts: [pinned, unpinned], conversations: [], now: now)
        )
        #expect(pinnedContext.contains("jasmine tea"))
        #expect(!pinnedContext.contains("black tea"))
    }
}
