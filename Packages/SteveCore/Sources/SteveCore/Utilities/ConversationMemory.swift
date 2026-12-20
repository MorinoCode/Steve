import Foundation

/// A compact, on-device summary of one conversation. Summaries are stored in
/// `MemoryStore` so Steve can recall past conversations and answer
/// "remember when I said...".
public struct ConversationSummary: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var summary: String
    /// Short user statements from the conversation, used for memory recall.
    public var highlights: [String]
    public var messageCount: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        summary: String,
        highlights: [String] = [],
        messageCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.highlights = highlights
        self.messageCount = messageCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Deterministic, offline conversation summarizer. It keeps the first user
/// request as the title, a few user/assistant exchanges as the summary, and
/// user statements as searchable highlights.
public enum ConversationSummarizer {
    public static func summarize(
        messages: [ChatMessage],
        id: UUID = UUID(),
        title: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) -> ConversationSummary? {
        let visible = messages.filter { message in
            guard message.role == .user || message.role == .assistant else { return false }
            return !clean(message.content).isEmpty
        }
        guard !visible.isEmpty else { return nil }

        let userMessages = visible
            .filter { $0.role == .user }
            .map { clean($0.content) }
            .filter { !$0.isEmpty }

        let firstUser = userMessages.first ?? clean(visible[0].content)
        let providedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle: String
        if !providedTitle.isEmpty, providedTitle != "Conversation" {
            resolvedTitle = String(providedTitle.prefix(80))
        } else {
            resolvedTitle = String((firstUser.isEmpty ? "Conversation" : firstUser).prefix(60))
        }

        var exchanges: [(user: String, assistant: String)] = []
        var pendingUser: String?
        for message in visible {
            let content = clean(message.content)
            if message.role == .user {
                if let pendingUser, !pendingUser.isEmpty {
                    exchanges.append((pendingUser, ""))
                }
                pendingUser = content
            } else if let current = pendingUser {
                exchanges.append((current, content))
                pendingUser = nil
            }
        }
        if let pendingUser, !pendingUser.isEmpty {
            exchanges.append((pendingUser, ""))
        }

        let selected: [(user: String, assistant: String)]
        if exchanges.count <= 4 {
            selected = exchanges
        } else {
            selected = Array(exchanges.prefix(2)) + Array(exchanges.suffix(2))
        }
        let parts = selected.map { exchange -> String in
            let userPart = String(exchange.user.prefix(160))
            guard !exchange.assistant.isEmpty else { return "User: \(userPart)" }
            return "User: \(userPart) | Steve: \(firstSentence(exchange.assistant, maxLength: 160))"
        }
        var summary = parts.joined(separator: " · ")
        if summary.count > 700 {
            summary = String(summary.prefix(700)) + "…"
        }
        if summary.isEmpty {
            summary = String(firstUser.prefix(200))
        }

        var highlights: [String] = []
        for user in userMessages {
            let short = String(user.prefix(220))
            if !highlights.contains(where: { $0.caseInsensitiveCompare(short) == .orderedSame }) {
                highlights.append(short)
            }
        }
        if highlights.count > 12 {
            highlights = Array(highlights.prefix(6)) + Array(highlights.suffix(6))
        }

        return ConversationSummary(
            id: id,
            title: resolvedTitle,
            summary: summary,
            highlights: highlights,
            messageCount: visible.count,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    static func clean(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstSentence(_ raw: String, maxLength: Int) -> String {
        let text = clean(raw)
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// The result of saving a memory fact.
public struct MemoryAddResult: Equatable, Sendable {
    public let inserted: Bool
    public let fact: MemoryFact

    public init(inserted: Bool, fact: MemoryFact) {
        self.inserted = inserted
        self.fact = fact
    }
}

/// Stores memory facts and past conversation summaries on this device.
/// Thread-safe and injectable for tests (`inMemory` or an isolated suite).
public final class MemoryStore: @unchecked Sendable {
    public static let shared = MemoryStore()

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let factsKey: String
    private let conversationsKey: String
    private let maxConversationSummaries = 50
    private var memoryFacts: [MemoryFact] = []
    private var memoryConversations: [ConversationSummary] = []

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        factsKey: String = "steve.memories",
        conversationsKey: String = "steve.conversationSummaries.v1"
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.factsKey = factsKey
        self.conversationsKey = conversationsKey
    }

    // MARK: - Facts

    public func loadFacts() -> [MemoryFact] {
        lock.lock()
        defer { lock.unlock() }
        return readFactsLocked()
    }

    /// Adds a fact unless an identical fact already exists (case-insensitive,
    /// normalized whitespace and Persian characters). Returns `nil` for empty text.
    @discardableResult
    public func addFact(
        _ raw: String,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        isPinned: Bool = false,
        confidence: Double = 0.8,
        source: MemoryFactSource = .explicit
    ) -> MemoryAddResult? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        lock.lock()
        var facts = readFactsLocked()
        let key = Self.dedupeKey(text)
        if let existing = facts.first(where: { Self.dedupeKey($0.text) == key }) {
            lock.unlock()
            return MemoryAddResult(inserted: false, fact: existing)
        }
        let fact = MemoryFact(
            text: text,
            createdAt: createdAt,
            updatedAt: updatedAt ?? createdAt,
            isPinned: isPinned,
            confidence: confidence,
            source: source
        )
        facts.append(fact)
        writeFactsLocked(facts)
        lock.unlock()
        NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        return MemoryAddResult(inserted: true, fact: fact)
    }

    /// Adds several facts and returns how many were new.
    @discardableResult
    public func addFacts(
        _ texts: [String],
        createdAt: Date = Date(),
        source: MemoryFactSource = .explicit
    ) -> Int {
        var inserted = 0
        for text in texts {
            if addFact(text, createdAt: createdAt, source: source)?.inserted == true {
                inserted += 1
            }
        }
        return inserted
    }

    /// Edits a saved fact. Returns the updated fact, `nil` when the id is not
    /// found, the new text is empty, or another fact already has the same
    /// normalized text.
    @discardableResult
    public func updateFact(id: UUID, newText raw: String) -> MemoryFact? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        lock.lock()
        var facts = readFactsLocked()
        guard let index = facts.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        let key = Self.dedupeKey(text)
        if let duplicate = facts.first(where: { $0.id != id && Self.dedupeKey($0.text) == key }) {
            lock.unlock()
            return duplicate.id == id ? facts[index] : nil
        }
        if Self.dedupeKey(facts[index].text) == key {
            let unchanged = facts[index]
            lock.unlock()
            return unchanged
        }
        facts[index].text = text
        facts[index].updatedAt = Date()
        let updated = facts[index]
        writeFactsLocked(facts)
        lock.unlock()
        NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        return updated
    }

    /// Pins or unpins a fact. Pinned facts get a ranking boost in recall and
    /// are kept in prompt context when space is tight.
    @discardableResult
    public func setFactPinned(id: UUID, pinned: Bool) -> MemoryFact? {
        lock.lock()
        var facts = readFactsLocked()
        guard let index = facts.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        guard facts[index].isPinned != pinned else {
            let unchanged = facts[index]
            lock.unlock()
            return unchanged
        }
        facts[index].isPinned = pinned
        facts[index].updatedAt = Date()
        let updated = facts[index]
        writeFactsLocked(facts)
        lock.unlock()
        NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        return updated
    }

    /// Merges facts from another device or backup without duplicate facts.
    /// Newer `updatedAt` wins for the same id; pins are never lost. Returns the
    /// number of facts that were inserted or changed.
    @discardableResult
    public func mergeFacts(_ incoming: [MemoryFact], notify: Bool = true) -> Int {
        guard !incoming.isEmpty else { return 0 }
        lock.lock()
        var facts = readFactsLocked()
        var changed = 0
        for raw in incoming {
            let text = raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let key = Self.dedupeKey(text)
            if let index = facts.firstIndex(where: { $0.id == raw.id }) {
                var merged = facts[index]
                let incomingIsNewer = raw.updatedAt > merged.updatedAt
                if incomingIsNewer {
                    merged.text = text
                    merged.updatedAt = raw.updatedAt
                    merged.confidence = raw.confidence
                    merged.source = raw.source
                }
                merged.createdAt = min(merged.createdAt, raw.createdAt)
                if raw.isPinned {
                    merged.isPinned = true
                }
                if merged != facts[index] {
                    facts[index] = merged
                    changed += 1
                }
                continue
            }
            if let duplicateIndex = facts.firstIndex(where: { Self.dedupeKey($0.text) == key }) {
                var existing = facts[duplicateIndex]
                let before = existing
                if raw.updatedAt > existing.updatedAt {
                    existing.text = text
                    existing.updatedAt = raw.updatedAt
                    existing.confidence = raw.confidence
                    existing.source = raw.source
                }
                existing.createdAt = min(existing.createdAt, raw.createdAt)
                if raw.isPinned {
                    existing.isPinned = true
                }
                if existing != before {
                    facts[duplicateIndex] = existing
                    changed += 1
                }
                continue
            }
            var copy = raw
            copy.text = text
            if copy.updatedAt < copy.createdAt {
                copy.updatedAt = copy.createdAt
            }
            facts.append(copy)
            changed += 1
        }
        if changed > 0 {
            writeFactsLocked(facts)
        }
        lock.unlock()
        if changed > 0, notify {
            NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        }
        return changed
    }

    /// Explicit import alias for sync/backup callers.
    @discardableResult
    public func importFacts(_ incoming: [MemoryFact], notify: Bool = true) -> Int {
        mergeFacts(incoming, notify: notify)
    }

    /// Canonical comparison key for dedupe and sync (case, punctuation,
    /// whitespace, Arabic/Persian letter forms, and ZWNJ normalized).
    public static func dedupeKey(_ raw: String) -> String {
        let key = MemoryRecall.normalize(raw)
        return key.isEmpty
            ? raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            : key
    }

    @discardableResult
    public func deleteFact(id: UUID) -> MemoryFact? {
        lock.lock()
        var facts = readFactsLocked()
        guard let index = facts.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        let removed = facts.remove(at: index)
        writeFactsLocked(facts)
        lock.unlock()
        NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        return removed
    }

    @discardableResult
    public func clearFacts() -> Int {
        lock.lock()
        let facts = readFactsLocked()
        guard !facts.isEmpty else {
            lock.unlock()
            return 0
        }
        writeFactsLocked([])
        lock.unlock()
        NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        return facts.count
    }

    // MARK: - Past conversations

    public func loadConversationSummaries() -> [ConversationSummary] {
        lock.lock()
        defer { lock.unlock() }
        return readConversationsLocked().sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.createdAt > rhs.createdAt
        }
    }

    /// Inserts or replaces a conversation summary by id, keeping the newest 50.
    public func upsertConversationSummary(_ summary: ConversationSummary, notify: Bool = true) {
        lock.lock()
        var conversations = readConversationsLocked()
        if let index = conversations.firstIndex(where: { $0.id == summary.id }) {
            conversations[index] = summary
        } else {
            conversations.append(summary)
        }
        conversations.sort { $0.updatedAt > $1.updatedAt }
        if conversations.count > maxConversationSummaries {
            conversations = Array(conversations.prefix(maxConversationSummaries))
        }
        writeConversationsLocked(conversations)
        lock.unlock()
        if notify {
            NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        }
    }

    /// Merges summaries from another device or backup by id; the newer
    /// `updatedAt` wins. Keeps the newest 50 summaries. Returns how many records
    /// were inserted or changed.
    @discardableResult
    public func mergeConversationSummaries(_ incoming: [ConversationSummary], notify: Bool = true) -> Int {
        guard !incoming.isEmpty else { return 0 }
        lock.lock()
        var conversations = readConversationsLocked()
        var changed = 0
        for summary in incoming {
            if let index = conversations.firstIndex(where: { $0.id == summary.id }) {
                if summary.updatedAt > conversations[index].updatedAt {
                    conversations[index] = summary
                    changed += 1
                }
            } else {
                conversations.append(summary)
                changed += 1
            }
        }
        if changed > 0 {
            conversations.sort { $0.updatedAt > $1.updatedAt }
            let beforeCount = conversations.count
            if conversations.count > maxConversationSummaries {
                conversations = Array(conversations.prefix(maxConversationSummaries))
            }
            writeConversationsLocked(conversations)
            if conversations.count != beforeCount {
                changed += beforeCount - conversations.count
            }
        }
        lock.unlock()
        if changed > 0, notify {
            NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        }
        return changed
    }

    /// Explicit import alias for sync/backup callers.
    @discardableResult
    public func importConversationSummaries(_ incoming: [ConversationSummary], notify: Bool = true) -> Int {
        mergeConversationSummaries(incoming, notify: notify)
    }

    @discardableResult
    public func deleteConversationSummary(id: UUID) -> Bool {
        lock.lock()
        var conversations = readConversationsLocked()
        guard let index = conversations.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        conversations.remove(at: index)
        writeConversationsLocked(conversations)
        lock.unlock()
        NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        return true
    }

    @discardableResult
    public func clearConversationSummaries() -> Int {
        lock.lock()
        let conversations = readConversationsLocked()
        guard !conversations.isEmpty else {
            lock.unlock()
            return 0
        }
        writeConversationsLocked([])
        lock.unlock()
        NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        return conversations.count
    }

    // MARK: - Private storage

    private func readFactsLocked() -> [MemoryFact] {
        guard let defaults else { return memoryFacts }
        guard let data = defaults.data(forKey: factsKey),
              let facts = try? JSONDecoder().decode([MemoryFact].self, from: data) else {
            return []
        }
        return facts
    }

    private func writeFactsLocked(_ facts: [MemoryFact]) {
        guard let defaults else {
            memoryFacts = facts
            return
        }
        if let data = try? JSONEncoder().encode(facts) {
            defaults.set(data, forKey: factsKey)
        }
    }

    private func readConversationsLocked() -> [ConversationSummary] {
        guard let defaults else { return memoryConversations }
        guard let data = defaults.data(forKey: conversationsKey),
              let conversations = try? JSONDecoder().decode([ConversationSummary].self, from: data) else {
            return []
        }
        return conversations
    }

    private func writeConversationsLocked(_ conversations: [ConversationSummary]) {
        guard let defaults else {
            memoryConversations = conversations
            return
        }
        if let data = try? JSONEncoder().encode(conversations) {
            defaults.set(data, forKey: conversationsKey)
        }
    }
}

/// One search result from saved facts and past conversation summaries.
public struct MemoryRecallHit: Hashable, Sendable, Identifiable {
    public enum Source: String, Hashable, Sendable {
        case fact
        case conversation
    }

    public let id: String
    public let source: Source
    public let title: String
    public let text: String
    public let date: Date

    public init(id: String, source: Source, title: String, text: String, date: Date) {
        self.id = id
        self.source = source
        self.title = title
        self.text = text
        self.date = date
    }
}

/// Bilingual token and semantic search over memory facts and past
/// conversations. Deterministic and offline: exact tokens, light stemming,
/// curated synonym concepts, typo tolerance, and pin/recency boosts.
public enum MemoryRecall {
    private static let stopwords: Set<String> = [
        "remember", "when", "what", "did", "do", "does", "you", "your", "yours",
        "i", "im", "me", "my", "we", "us", "our", "said", "say", "says", "tell",
        "told", "ask", "asked", "about", "that", "this", "the", "a", "an", "of",
        "to", "in", "on", "for", "and", "or", "was", "were", "is", "are", "have",
        "has", "had", "anything", "something", "memory", "memories", "recall",
        "past", "conversation", "conversations", "earlier", "before", "last",
        "time", "previously", "know", "can", "could", "please", "from", "with",
        "it", "if", "anything", "happened",
        "یادت", "یادم", "هست", "میاد", "می", "آید", "که", "چی", "چیزی", "چیز",
        "درباره", "درمورد", "در", "مورد", "گفتم", "گفت", "گفتی", "به", "از",
        "من", "ما", "تو", "شما", "رو", "را", "چه", "بود", "داشتم", "حرف",
        "حرفی", "زدیم", "مکالمه", "مکالمات", "گفتگو", "قبلی", "گذشته",
        "حافظه", "بگو", "نشون", "بده", "کن", "کنم", "هم", "یه", "یک", "و",
        "اگه", "اگر", "چند", "وقت", "قبل", "داشتیم", "کردیم",
        "کجا", "کی", "چطور", "چگونه", "چطوری", "آیا", "میشه", "می‌شه",
        "koja", "chi", "che", "key", "chera", "chetori", "mishe", "mitooni",
    ]

    /// Curated bilingual synonym groups. Concrete topics only, so a query about
    /// tea never pulls in unrelated facts just because both are preferences.
    private static let conceptGroups: [[String]] = [
        ["dentist", "dental", "tooth", "teeth", "دندان", "دندانپزشک", "دندانپزشکی"],
        ["doctor", "physician", "clinic", "hospital", "پزشک", "دکتر", "بیمارستان", "درمانگاه"],
        ["job", "work", "works", "working", "career", "occupation", "شغل", "کار", "حرفه"],
        ["travel", "trip", "traveling", "travelling", "flight", "vacation", "holiday", "سفر", "پرواز", "تعطیلات"],
        ["food", "meal", "meals", "eat", "eating", "dinner", "lunch", "غذا", "ناهار", "شام"],
        ["coffee", "قهوه"],
        ["tea", "چای"],
        ["car", "vehicle", "drive", "driving", "ماشین", "خودرو", "رانندگی"],
        ["home", "house", "apartment", "live", "living", "خانه", "آپارتمان", "زندگی"],
        ["family", "spouse", "wife", "husband", "child", "children", "خانواده", "همسر", "فرزند", "بچه"],
        ["book", "books", "read", "reading", "کتاب", "خواندن"],
        ["music", "song", "songs", "listen", "listening", "موسیقی", "آهنگ"],
        ["sport", "sports", "exercise", "gym", "workout", "ورزش", "باشگاه"],
        ["study", "studies", "learn", "learning", "course", "class", "درس", "یادگیری", "کلاس"],
        ["prefer", "prefers", "preference", "preferences", "favorite", "favourite", "ترجیح"],
        ["name", "called", "اسم", "نام"],
        ["allergy", "allergic", "allergies", "حساسیت"],
        ["birthday", "born", "تولد"],
        ["phone", "mobile", "تلفن", "موبایل"],
        ["email", "mail", "ایمیل"],
    ]

    private static let conceptLookup: [String: Set<Int>] = {
        var lookup: [String: Set<Int>] = [:]
        for (index, group) in conceptGroups.enumerated() {
            for term in group {
                for token in normalize(term).split(separator: " ") {
                    let value = String(token)
                    lookup[value, default: []].insert(index)
                    lookup[englishStem(value), default: []].insert(index)
                }
            }
        }
        return lookup
    }()

    /// Normalizes Persian characters, removes punctuation, and lowercases.
    public static func normalize(_ raw: String) -> String {
        var text = raw.lowercased()
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: "\u{200F}", with: "")
            .replacingOccurrences(of: "\u{200E}", with: "")
        text = String(text.unicodeScalars.filter { scalar in
            let value = scalar.value
            return !(0x064B...0x065F).contains(value) && value != 0x0670
        })
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else {
                result.append(" ")
            }
        }
        return result
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Splits text into meaningful search terms.
    public static func tokenize(_ raw: String) -> [String] {
        normalize(raw)
            .split(separator: " ")
            .map(String.init)
            .filter { token in
                guard token.count >= 2 || token.allSatisfy(\.isNumber) else { return false }
                return !stopwords.contains(token)
            }
    }

    /// True when every query term is present in the text (exact, common
    /// singular/plural stem, or one-letter spelling difference).
    public static func matches(_ text: String, query: String) -> Bool {
        let tokens = tokenize(query)
        if !tokens.isEmpty {
            let textTokens = tokenize(text)
            return tokens.allSatisfy { queryToken in
                textTokens.contains { textToken in
                    strictTokenMatch(queryToken, textToken)
                }
            }
        }
        let needle = normalize(query)
        return !needle.isEmpty && normalize(text).contains(needle)
    }

    /// Ranked recall search. `limit` caps the results. Existing callers keep
    /// the same signature; `now` is injectable for deterministic tests.
    public static func search(
        query: String,
        facts: [MemoryFact],
        conversations: [ConversationSummary],
        limit: Int = 5,
        now: Date = Date()
    ) -> [MemoryRecallHit] {
        let queryTokens = tokenize(query)
        guard !queryTokens.isEmpty, limit > 0 else { return [] }

        var scored: [(score: Double, order: Int, hit: MemoryRecallHit)] = []
        var order = 0

        for fact in facts {
            let baseScore = relevanceScore(queryTokens: queryTokens, text: fact.text)
            guard baseScore > 0 else { continue }
            var score = baseScore
            if fact.isPinned { score += 1.5 }
            score += max(0, fact.confidence - 0.5) * 0.3
            score += recencyBoost(date: fact.updatedAt, now: now)
            scored.append((
                score,
                order,
                MemoryRecallHit(
                    id: "fact-\(fact.id.uuidString)",
                    source: .fact,
                    title: "Memory",
                    text: fact.text,
                    date: fact.createdAt
                )
            ))
            order += 1
        }

        for conversation in conversations {
            let searchable = ([conversation.title, conversation.summary] + conversation.highlights).joined(separator: " ")
            let baseScore = relevanceScore(queryTokens: queryTokens, text: searchable)
            guard baseScore > 0 else { continue }
            var bestHighlightScore = 0.0
            var bestHighlight: String?
            for highlight in conversation.highlights {
                let score = rawTokenScore(queryTokens: queryTokens, text: highlight)
                if score > bestHighlightScore {
                    bestHighlightScore = score
                    bestHighlight = highlight
                }
            }
            let text = bestHighlight ?? conversation.summary
            let score = baseScore + recencyBoost(date: conversation.updatedAt, now: now) * 0.6
            scored.append((
                score,
                order,
                MemoryRecallHit(
                    id: "conversation-\(conversation.id.uuidString)",
                    source: .conversation,
                    title: conversation.title,
                    text: text,
                    date: conversation.updatedAt
                )
            ))
            order += 1
        }

        return scored
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.0001 { return lhs.score > rhs.score }
                return lhs.order < rhs.order
            }
            .prefix(limit)
            .map(\.hit)
    }

    /// Compact context for prompt injection. Returns only memories that are
    /// relevant to the current request. When the query is empty, pinned facts
    /// are returned so the user's most important preferences stay available.
    public static func relevantContext(
        query: String,
        facts: [MemoryFact],
        conversations: [ConversationSummary],
        limit: Int = 4,
        now: Date = Date()
    ) -> String? {
        let capped = max(1, limit)
        let hits = search(
            query: query,
            facts: facts,
            conversations: conversations,
            limit: capped,
            now: now
        )
        var lines: [String] = []
        if hits.isEmpty {
            guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            for fact in facts.filter(\.isPinned).prefix(capped) {
                lines.append("- \(fact.text)")
            }
            guard !lines.isEmpty else { return nil }
        } else {
            for hit in hits {
                switch hit.source {
                case .fact:
                    lines.append("- \(hit.text)")
                case .conversation:
                    lines.append("- Past conversation \"\(hit.title)\": \(hit.text)")
                }
            }
        }
        return ([ "Relevant saved memory (use only when it helps the user's request):" ] + lines).joined(separator: "\n")
    }

    // MARK: - Scoring

    private static func relevanceScore(queryTokens: [String], text: String) -> Double {
        let score = rawTokenScore(queryTokens: queryTokens, text: text)
        guard score > 0 else { return 0 }
        let coverage = score / Double(max(1, queryTokens.count))
        return (coverage >= 0.33 || score >= 1.0) ? score : 0
    }

    private static func rawTokenScore(queryTokens: [String], text: String) -> Double {
        let textTokens = tokenize(text)
        guard !textTokens.isEmpty else { return 0 }
        var total = 0.0
        for queryToken in queryTokens {
            var best = 0.0
            for textToken in textTokens {
                best = max(best, tokenScore(queryToken: queryToken, textToken: textToken))
                if best >= 1.0 { break }
            }
            total += best
        }
        return total
    }

    private static func strictTokenMatch(_ queryToken: String, _ textToken: String) -> Bool {
        if queryToken == textToken { return true }
        if englishStem(queryToken) == englishStem(textToken) { return true }
        if queryToken.count >= 3, textToken.count >= 3,
           abs(queryToken.count - textToken.count) <= 1,
           (queryToken.hasPrefix(textToken) || textToken.hasPrefix(queryToken)) {
            return true
        }
        return false
    }

    private static func tokenScore(queryToken: String, textToken: String) -> Double {
        if queryToken == textToken { return 1.0 }
        if englishStem(queryToken) == englishStem(textToken) { return 0.9 }
        if queryToken.count >= 3, textToken.count >= 3,
           abs(queryToken.count - textToken.count) <= 1,
           (queryToken.hasPrefix(textToken) || textToken.hasPrefix(queryToken)) {
            return 0.8
        }
        let queryConcepts = concepts(for: queryToken)
        if !queryConcepts.isEmpty, !queryConcepts.isDisjoint(with: concepts(for: textToken)) {
            // Same-language synonyms are strong; cross-language concept matches
            // are useful for single-topic queries but must not make a two-word
            // query match when the specific word is missing.
            return isPersianToken(queryToken) == isPersianToken(textToken) ? 0.9 : 0.65
        }
        if queryToken.count >= 4, textToken.count >= 4 {
            let similarity = normalizedEditSimilarity(queryToken, textToken)
            if similarity >= 0.85 {
                return 0.75 * similarity
            }
        }
        return 0
    }

    private static func isPersianToken(_ token: String) -> Bool {
        token.unicodeScalars.contains { scalar in
            (0x0600...0x06FF).contains(scalar.value) || (0x0750...0x077F).contains(scalar.value)
        }
    }

    private static func concepts(for token: String) -> Set<Int> {
        if let direct = conceptLookup[token] { return direct }
        let stemmed = englishStem(token)
        if stemmed != token, let mapped = conceptLookup[stemmed] { return mapped }
        return []
    }

    /// Light English stemmer. Persian tokens are left unchanged.
    static func englishStem(_ token: String) -> String {
        let isASCII = token.unicodeScalars.allSatisfy { $0.isASCII }
        guard isASCII, token.count > 3 else { return token }
        if token.hasSuffix("ies"), token.count > 4 {
            return String(token.dropLast(3)) + "y"
        }
        if token.hasSuffix("ing"), token.count > 5 {
            return String(token.dropLast(3))
        }
        if token.hasSuffix("ed"), token.count > 4 {
            return String(token.dropLast(2))
        }
        if token.hasSuffix("es"), token.count > 4 {
            if token.hasSuffix("ches") || token.hasSuffix("shes") || token.hasSuffix("xes")
                || token.hasSuffix("zes") || token.hasSuffix("sses") || token.hasSuffix("oes") {
                return String(token.dropLast(2))
            }
        }
        if token.hasSuffix("s"), !token.hasSuffix("ss"), token.count > 3 {
            return String(token.dropLast())
        }
        return token
    }

    private static func normalizedEditSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs)
        let b = Array(rhs)
        let maxLength = max(a.count, b.count)
        guard maxLength > 0 else { return 1 }
        let distance = editDistance(a, b)
        return 1.0 - Double(distance) / Double(maxLength)
    }

    private static func editDistance(_ lhs: [Character], _ rhs: [Character]) -> Int {
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        var previous = Array(0...rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            current[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            previous = current
        }
        return previous[rhs.count]
    }

    private static func recencyBoost(date: Date, now: Date) -> Double {
        let ageDays = max(0, now.timeIntervalSince(date)) / 86_400
        return 0.25 * exp(-ageDays / 30.0)
    }
}

/// Stores small conversation preferences shared by the app, tools, and
/// `ConversationManager`: reply length and continuous conversation mode.
public final class AssistantPreferencesStore: @unchecked Sendable {
    public static let shared = AssistantPreferencesStore()

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let replyLengthKey: String
    private let continueConversationKey: String
    private var memoryReplyLength: ReplyLength = .normal
    private var memoryContinueConversation = true

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        replyLengthKey: String = "steve.replyLength",
        continueConversationKey: String = "steve.continueConversation"
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.replyLengthKey = replyLengthKey
        self.continueConversationKey = continueConversationKey
    }

    public func loadReplyLength() -> ReplyLength {
        lock.lock()
        defer { lock.unlock() }
        if let defaults {
            guard let raw = defaults.string(forKey: replyLengthKey) else { return .normal }
            return ReplyLength(rawValue: raw) ?? .normal
        }
        return memoryReplyLength
    }

    public func saveReplyLength(_ length: ReplyLength) {
        lock.lock()
        if let defaults {
            defaults.set(length.rawValue, forKey: replyLengthKey)
        } else {
            memoryReplyLength = length
        }
        lock.unlock()
        NotificationCenter.default.post(name: .steveAssistantPreferencesChanged, object: nil)
    }

    /// Defaults to on so Steve keeps listening for a follow-up after replies.
    public func loadContinueConversation() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let defaults {
            guard defaults.object(forKey: continueConversationKey) != nil else { return true }
            return defaults.bool(forKey: continueConversationKey)
        }
        return memoryContinueConversation
    }

    public func saveContinueConversation(_ enabled: Bool) {
        lock.lock()
        if let defaults {
            defaults.set(enabled, forKey: continueConversationKey)
        } else {
            memoryContinueConversation = enabled
        }
        lock.unlock()
        NotificationCenter.default.post(name: .steveAssistantPreferencesChanged, object: nil)
    }
}

public extension Notification.Name {
    /// Posted when facts or past conversation summaries change in `MemoryStore`.
    static let steveMemoryStoreChanged = Notification.Name("com.steve.assistant.memoryStoreChanged")
    /// Posted when reply length or continuous conversation changes.
    static let steveAssistantPreferencesChanged = Notification.Name("com.steve.assistant.preferencesChanged")
}
