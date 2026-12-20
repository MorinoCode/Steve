import Foundation

/// Where a saved fact came from. Older saved facts decode as `.explicit`.
public enum MemoryFactSource: String, Codable, CaseIterable, Hashable, Sendable {
    case explicit
    case automatic
    case imported
}

/// One saved long-term memory about the user. Memories stay on device and can
/// be viewed or deleted in Settings.
///
/// Decoding is backward compatible with the original `steve.memories` JSON
/// payload (`id`, `text`, `createdAt`). Missing new fields use safe defaults so
/// existing memories always load after an update.
public struct MemoryFact: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var text: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isPinned: Bool
    public var confidence: Double
    public var source: MemoryFactSource

    public init(
        id: UUID = UUID(),
        text: String,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        isPinned: Bool = false,
        confidence: Double = 0.8,
        source: MemoryFactSource = .explicit
    ) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.isPinned = isPinned
        self.confidence = min(max(confidence, 0), 1)
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case text
        case createdAt
        case updatedAt
        case isPinned
        case confidence
        case source
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try container.decode(String.self, forKey: .text)
        let created = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        createdAt = created
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? created
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        let decodedConfidence = try container.decodeIfPresent(Double.self, forKey: .confidence) ?? 0.8
        confidence = min(max(decodedConfidence, 0), 1)
        source = try container.decodeIfPresent(MemoryFactSource.self, forKey: .source) ?? .explicit
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(isPinned, forKey: .isPinned)
        try container.encode(confidence, forKey: .confidence)
        try container.encode(source, forKey: .source)
    }
}

/// Lightweight, deterministic extraction of facts worth remembering across
/// conversations (name, preferences, explicit "remember that ..." requests).
public enum MemoryExtractor {
    /// Extracts zero or one memory from a user message. Returns formatted
    /// third-person facts such as "The user's name is Sara."
    public static func extract(from raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isQuestion(trimmed), !looksLikeRecall(trimmed) else { return [] }
        if let remembered = explicitRememberFact(trimmed) {
            let formatted = formatRememberedFact(remembered)
            return formatted.isEmpty ? [] : [formatted]
        }
        guard !looksLikeCommand(trimmed), !looksLikeThirdPerson(trimmed) else { return [] }
        if let persianName = persianNameFact(trimmed) {
            return [persianName]
        }
        if let persian = persianFact(trimmed) {
            return [persian]
        }
        if let decision = englishDecisionFact(trimmed) {
            return [decision]
        }
        if let fact = selfFact(trimmed) {
            return [fact]
        }
        if let finglish = finglishFact(trimmed) {
            return [finglish]
        }
        return []
    }

    /// Formats a raw fact the same way `extract(from:)` does, so direct
    /// "remember that..." commands and automatic extraction produce the same
    /// saved text and deduplicate cleanly.
    public static func normalizedMemoryText(_ raw: String) -> String? {
        let cleaned = cleanFact(raw)
        guard !cleaned.isEmpty else { return nil }
        if let extracted = extract(from: cleaned).first {
            return extracted
        }
        if cleaned.lowercased().hasPrefix("the user ") {
            return cleaned.hasSuffix(".") || cleaned.hasSuffix("!") ? cleaned : cleaned + "."
        }
        return "The user wants Steve to remember: \(cleaned)."
    }

    // MARK: - Guards

    /// Recall phrases like "remember when I said..." or "یادت هست..." ask
    /// about memory; they must never be saved as new facts.
    private static func looksLikeRecall(_ text: String) -> Bool {
        let lower = cleanFact(text).lowercased()
        let prefixes = [
            "remember when ", "remember what ", "remember how ", "remember where ",
            "remember who ", "remember if ", "remember whether ", "do you remember",
            "یادت هست", "یادت میاد", "یادت می‌آید", "یادت می آید", "یادت باشد چه",
            "yadet hast", "yadet miad", "yadet mi ayad",
        ]
        if prefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        return false
    }

    private static func isQuestion(_ text: String) -> Bool {
        if text.hasSuffix("?") || text.hasSuffix("؟") { return true }
        let lower = text.lowercased()
        let questionPrefixes = [
            "how ", "why ", "what ", "when ", "where ", "who ", "which ",
            "do you ", "can you ", "could you ", "would you ", "will you ", "are you ",
            "چطور", "چگونه", "چرا", "آیا", "چیه", "چیست",
            "چی ", "چه ", "کی ", "کجا ", "چند ", "میشه ", "میتونی ", "می‌شه ",
            "chi ", "che ", "koja", "key ", "chera", "chetori", "mishe", "mitooni",
        ]
        if questionPrefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        if lower.hasSuffix("چیه") || lower.hasSuffix("چیست") || lower.hasSuffix("چی‌یه") { return true }
        return false
    }

    /// Natural statements can look like commands ("remind me...", "open..."),
    /// and assistant/third-person text is never saved again as a new fact.
    private static func looksLikeCommand(_ raw: String) -> Bool {
        let lower = stripLeadingFillers(cleanFact(raw)).lowercased()
        let prefixes = [
            "remind ", "remind me", "set a ", "set an ", "set timer", "set alarm",
            "cancel ", "open ", "play ", "pause ", "skip ", "search ", "google ",
            "find ", "show me", "tell me", "give me", "translate ", "convert ",
            "call ", "text ", "message ", "email me", "schedule ", "book ",
            "create ", "add ", "delete ", "forget ", "turn ", "switch ",
            "start a timer", "stop ", "list ", "what ", "when ", "where ",
            "who ", "why ", "how ", "which ", "do you ", "can you ", "could you ",
            "would you ", "will you ", "is it ", "are you ",
            "یادم بنداز", "یادم بینداز", "یادآوری", "تایمر", "آلارم", "باز کن",
            "باز کن ", "پخش کن", "نگه دار", "ترجمه", "جستجو", "سرچ", "لغو",
            "حذف", "فراموش", "نشان بده", "نشون بده", "بگو ", "تنظیمات", "بزن",
            "yadam bendaz", "yadet bashad ke", "timer ", "alarm ", "baz kon",
            "play kon", "pause kon", "tarjome", "search ", "cancel ", "delete ",
            "forget ", "neshoon bedeh", "begoo ",
        ]
        return prefixes.contains { lower.hasPrefix($0) }
    }

    private static func looksLikeThirdPerson(_ raw: String) -> Bool {
        let lower = cleanFact(raw).lowercased()
        let prefixes = ["the user ", "user ", "steve ", "assistant ", "chatgpt ", "کاربر "]
        return prefixes.contains { lower.hasPrefix($0) }
    }

    // MARK: - Explicit remember requests

    private static func explicitRememberFact(_ text: String) -> String? {
        let stripped = stripLeadingFillers(text)
        // "Remember to call mom" is a reminder command, not a memory fact.
        if stripped.lowercased().hasPrefix("remember to ") { return nil }
        let patterns = [
            #"^(?:please\s+)?remember\s+(?:that\s+)?(.+)$"#,
            #"^(?:یادت باشه|یادت باشد|به خاطر بسپار|یادداشت کن)\s+(.+)$"#,
        ]
        for pattern in patterns {
            if let match = firstGroup(pattern: pattern, in: stripped) {
                let cleaned = cleanFact(match)
                guard cleaned.count >= 2, !isQuestion(cleaned) else { return nil }
                return cleaned
            }
        }
        return nil
    }

    private static func formatRememberedFact(_ fact: String) -> String {
        let lower = fact.lowercased()
        if lower.hasPrefix("my name is ") || lower.hasPrefix("my name's ") {
            let name = dropPrefix(fact, options: ["my name is ", "my name's "])
            return cleanedName(name).map { "The user's name is \($0)." } ?? ""
        }
        if lower.hasPrefix("call me ") {
            let name = dropPrefix(fact, options: ["call me "])
            return cleanedName(name).map { "The user's name is \($0)." } ?? ""
        }
        if let persianName = persianNameFact(fact) {
            return persianName
        }
        if let persian = persianFact(fact) {
            return persian
        }
        if let decision = englishDecisionFact(fact) {
            return decision
        }
        if let selfFact = selfFact(fact) {
            return selfFact
        }
        if let finglish = finglishFact(fact) {
            return finglish
        }
        return "The user wants Steve to remember: \(fact)."
    }

    // MARK: - Self facts

    private static func selfFact(_ raw: String) -> String? {
        let fact = cleanFact(raw)
        let lower = fact.lowercased()

        if let habit = englishHabitFact(fact) {
            return habit
        }
        if let object = rewritten(fact, patterns: [["my name is ", "The user's name is "], ["my name's ", "The user's name is "], ["call me ", "The user's name is "]]) {
            return object
        }
        if let name = persianNameFact(fact) {
            return name
        }

        // "My favorite X is Y"
        if lower.hasPrefix("my favorite "), let range = fact.range(of: " is ", options: .caseInsensitive) {
            let subject = String(fact[..<range.lowerBound])
            let value = cleanFact(String(fact[range.upperBound...]))
            if !value.isEmpty {
                return "\(sentenceCase(subject)) is \(value)."
            }
        }

        let transforms: [(prefix: String, replacement: String)] = [
            ("i am allergic to ", "The user is allergic to "),
            ("i'm allergic to ", "The user is allergic to "),
            ("i am from ", "The user is from "),
            ("i'm from ", "The user is from "),
            ("i live in ", "The user lives in "),
            ("i work at ", "The user works at "),
            ("i work as ", "The user works as "),
            ("i work for ", "The user works for "),
            ("i study at ", "The user studies at "),
            ("i study ", "The user studies "),
            ("i don't eat ", "The user does not eat "),
            ("i do not eat ", "The user does not eat "),
            ("i can't eat ", "The user cannot eat "),
            ("i cannot eat ", "The user cannot eat "),
            ("i like ", "The user likes "),
            ("i love ", "The user loves "),
            ("i really like ", "The user really likes "),
            ("i enjoy ", "The user enjoys "),
            ("i prefer ", "The user prefers "),
            ("i hate ", "The user hates "),
            ("i dislike ", "The user dislikes "),
            ("i use ", "The user uses "),
            ("i usually use ", "The user usually uses "),
            ("i am learning ", "The user is learning "),
            ("i'm learning ", "The user is learning "),
            ("i speak ", "The user speaks "),
            ("i have a ", "The user has a "),
            ("i have an ", "The user has an "),
            ("i have ", "The user has "),
            ("i am ", "The user is "),
            ("i'm ", "The user is "),
        ]
        for transform in transforms where lower.hasPrefix(transform.prefix) {
            let remainder = dropPrefix(fact, options: [transform.prefix])
            let value = cleanFact(remainder)
            guard !value.isEmpty else { return nil }
            let sentence = transform.replacement + value
            return sentence.hasSuffix(".") || sentence.hasSuffix("!") ? sentence : sentence + "."
        }
        return nil
    }

    private static func rewritten(_ text: String, patterns: [[String]]) -> String? {
        let lower = text.lowercased()
        for pattern in patterns {
            guard pattern.count == 2 else { continue }
            let prefix = pattern[0]
            guard lower.hasPrefix(prefix) else { continue }
            let remainder = dropPrefix(text, options: [prefix])
            if prefix.contains("name") || prefix.contains("call") {
                guard let name = cleanedName(remainder) else { return nil }
                return "The user's name is \(name)."
            }
            let value = cleanFact(remainder)
            guard !value.isEmpty else { return nil }
            let result = pattern[1] + value
            return result.hasSuffix(".") || result.hasSuffix("!") ? result : result + "."
        }
        return nil
    }

    // MARK: - Automatic habits, plans, decisions, and preferences

    /// English frequency/negative/soft-preference statements that need a
    /// third-person verb: "I usually drink coffee" → "The user usually drinks coffee."
    private static func englishHabitFact(_ raw: String) -> String? {
        let fact = cleanFact(raw)
        let adverbs = ["usually", "often", "always", "sometimes", "normally", "rarely", "seldom"]
        for adverb in adverbs {
            if let remainder = droppingPrefix(fact, ["i \(adverb) don't ", "i \(adverb) do not "]) {
                return sentence("The user \(adverb) does not \(remainder)")
            }
            if let remainder = droppingPrefix(fact, ["i \(adverb) "]) {
                return sentence("The user \(adverb) \(thirdPersonVerbPhrase(remainder))")
            }
        }
        if let remainder = droppingPrefix(fact, ["i never "]) {
            return sentence("The user never \(thirdPersonVerbPhrase(remainder))")
        }
        if let remainder = droppingPrefix(fact, ["i don't ", "i do not "]) {
            return sentence("The user does not \(remainder)")
        }
        if let remainder = droppingPrefix(fact, ["i can't ", "i cannot "]) {
            return sentence("The user cannot \(remainder)")
        }
        if let remainder = droppingPrefix(fact, ["i'd rather ", "i would rather "]) {
            return sentence("The user would rather \(remainder)")
        }
        if let remainder = droppingPrefix(fact, ["i tend to "]) {
            return sentence("The user tends to \(remainder)")
        }
        if let remainder = droppingPrefix(fact, ["i'm trying to ", "i am trying to "]) {
            return sentence("The user is trying to \(remainder)")
        }
        return nil
    }

    /// Explicit decisions, plans, and "from now on" rules in English.
    private static func englishDecisionFact(_ raw: String) -> String? {
        let fact = cleanFact(raw)
        let lower = fact.lowercased()

        let decidedTo = ["i decided to ", "i've decided to ", "i have decided to "]
        if let remainder = droppingPrefix(fact, decidedTo) {
            return sentence("The user decided to \(remainder)")
        }
        let decidedThat = ["i decided that ", "i've decided that ", "i have decided that "]
        if let remainder = droppingPrefix(fact, decidedThat) {
            return sentence("The user decided that \(remainder)")
        }
        let planTo = ["i plan to ", "i'm planning to ", "i am planning to "]
        if let remainder = droppingPrefix(fact, planTo) {
            return sentence("The user plans to \(remainder)")
        }
        let planOn = ["i plan on ", "i'm planning on ", "i am planning on "]
        if let remainder = droppingPrefix(fact, planOn) {
            return sentence("The user plans on \(remainder)")
        }
        if let remainder = droppingPrefix(fact, ["my plan is to ", "my plan is "]) {
            let prefix = lower.hasPrefix("my plan is to ") ? "The user's plan is to " : "The user's plan is "
            return sentence("\(prefix)\(remainder)")
        }

        guard lower.hasPrefix("from now on") else { return nil }
        var rest = String(fact.dropFirst("from now on".count))
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,،:;-\t"))
        guard !rest.isEmpty else { return nil }
        let restLower = rest.lowercased()
        var predicate: String?
        if restLower.hasPrefix("i'll ") {
            rest = String(rest.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            predicate = rest.isEmpty ? nil : "will \(rest)"
        } else if restLower.hasPrefix("i'm ") {
            rest = String(rest.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            predicate = rest.isEmpty ? nil : thirdPersonVerbPhrase("am \(rest)")
        } else if restLower.hasPrefix("i am ") {
            rest = String(rest.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            predicate = rest.isEmpty ? nil : thirdPersonVerbPhrase("am \(rest)")
        } else if restLower.hasPrefix("i ") {
            rest = String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            predicate = clauseAfterSubjectI(rest)
        }
        if let predicate, !predicate.isEmpty {
            return sentence("The user \(predicate) from now on")
        }
        return sentence("The user's rule from now on: \(rest)")
    }

    private static func clauseAfterSubjectI(_ body: String) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let remainder = droppingPrefix(trimmed, ["don't ", "do not "]) {
            return "does not \(remainder)"
        }
        if let remainder = droppingPrefix(trimmed, ["can't ", "cannot "]) {
            return "cannot \(remainder)"
        }
        if let remainder = droppingPrefix(trimmed, ["am "]) {
            return "is \(remainder)"
        }
        if let remainder = droppingPrefix(trimmed, ["have "]) {
            return "has \(remainder)"
        }
        return thirdPersonVerbPhrase(trimmed)
    }

    private static func thirdPersonVerbPhrase(_ phrase: String) -> String {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first else { return trimmed }
        let rest = parts.count > 1 ? " " + parts[1] : ""
        return thirdPersonVerb(String(first)) + rest
    }

    private static func thirdPersonVerb(_ rawVerb: String) -> String {
        let verb = rawVerb.lowercased()
        let irregular: [String: String] = [
            "am": "is", "are": "is", "is": "is", "was": "was", "were": "was",
            "have": "has", "has": "has", "do": "does", "go": "goes",
            "don't": "does not", "can't": "cannot", "cannot": "cannot",
            "will": "will", "would": "would", "can": "can", "could": "could",
            "should": "should", "must": "must", "may": "may", "might": "might",
        ]
        if let mapped = irregular[verb] { return mapped }
        guard let last = verb.last else { return rawVerb }
        if last == "y", verb.count > 1 {
            let beforeY = verb[verb.index(verb.endIndex, offsetBy: -2)]
            if !"aeiou".contains(beforeY) {
                return String(verb.dropLast()) + "ies"
            }
        }
        if verb.hasSuffix("ch") || verb.hasSuffix("sh") || last == "s" || last == "x" || last == "z" || last == "o" {
            return verb + "es"
        }
        return verb + "s"
    }

    // MARK: - Persian and Finglish preferences, plans, and decisions

    private static func normalizePersianInput(_ raw: String) -> String {
        cleanFact(raw)
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: "\u{200F}", with: "")
            .replacingOccurrences(of: "\u{200E}", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Persian statements with an explicit subject/marker are converted to a
    /// clean third-person fact: "من چای را به قهوه ترجیح می‌دهم" →
    /// "کاربر چای را به قهوه ترجیح می‌دهد."
    private static func persianFact(_ raw: String) -> String? {
        let text = normalizePersianInput(raw)
        let startsWithMan = text.hasPrefix("من ")
        let startsFromNow = text.hasPrefix("از این به بعد")
        let startsDecision = text.hasPrefix("تصمیم گرفتم")
        let startsPreference = ["ترجیح می دهم", "ترجیح میدهم", "ترجیح میدم", "ترجیح می دم", "ترجیح می‌دم", "ترجیح می‌دهم", "ترجیح میدهم"].contains { text.hasPrefix($0) }
        guard startsWithMan || startsFromNow || startsDecision || startsPreference else { return nil }

        let firstPersonMarkers = [
            "هستم", "نیستم", "دارم", "ندارم", "دوست دارم", "دوست ندارم",
            "ترجیح", "تصمیم گرفتم", "می کنم", "میکنم", "می روم", "میروم", "میرم",
            "می خورم", "میخورم", "می نوشم", "مینوشم", "می خوانم", "میخوانم", "میخونم",
            "می بینم", "میبینم", "می شوم", "میشوم", "میشم", "بخورم", "بخوانم",
            "بروم", "ببینم", "بگیرم", "باشم", "کنم", "دارم", "داشتم", "بودم",
            "گفتم", "می خواهم", "میخوام", "می خوام", "نمی خواهم", "نمیخوام",
        ]
        guard firstPersonMarkers.contains(where: { text.contains($0) }) else { return nil }

        let body: String
        let prefix: String
        if startsWithMan {
            body = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            prefix = "کاربر "
        } else if startsFromNow {
            var rest = String(text.dropFirst("از این به بعد".count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,،:;-\t"))
            if rest.hasPrefix("من ") {
                rest = String(rest.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            }
            body = rest
            prefix = "کاربر از این به بعد "
        } else if startsDecision {
            body = text
            prefix = "کاربر "
        } else {
            body = text
            prefix = "کاربر "
        }
        guard !body.isEmpty else { return nil }
        let converted = persianThirdPerson(body)
        let result = prefix + converted
        return persianSentence(result)
    }

    private static func persianThirdPerson(_ text: String) -> String {
        // Longest phrases first so specific verbs win over generic endings.
        let replacements: [(String, String)] = [
            ("تصمیم گرفتم", "تصمیم گرفت"),
            ("ترجیح می دهم", "ترجیح می‌دهد"),
            ("ترجیح میدهم", "ترجیح می‌دهد"),
            ("ترجیح میدم", "ترجیح می‌دهد"),
            ("ترجیح می دم", "ترجیح می‌دهد"),
            ("ترجیح می‌دهم", "ترجیح می‌دهد"),
            ("ترجیح میدهم", "ترجیح می‌دهد"),
            ("ترجیح می‌دم", "ترجیح می‌دهد"),
            ("دوست ندارم", "دوست ندارد"),
            ("دوست دارم", "دوست دارد"),
            ("نمی خواهم", "نمی‌خواهد"),
            ("نمیخوام", "نمی‌خواهد"),
            ("نمی خوام", "نمی‌خواهد"),
            ("می خواهم", "می‌خواهد"),
            ("میخواهم", "می‌خواهد"),
            ("می خوام", "می‌خواهد"),
            ("یاد می گیرم", "یاد می‌گیرد"),
            ("یاد میگیرم", "یاد می‌گیرد"),
            ("یاد بگیرم", "یاد بگیرد"),
            ("استفاده می کنم", "استفاده می‌کند"),
            ("استفاده میکنم", "استفاده می‌کند"),
            ("زندگی می کنم", "زندگی می‌کند"),
            ("زندگی میکنم", "زندگی می‌کند"),
            ("کار می کنم", "کار می‌کند"),
            ("کار میکنم", "کار می‌کند"),
            ("می روم", "می‌رود"),
            ("میروم", "می‌رود"),
            ("میرم", "می‌رود"),
            ("می رم", "می‌رود"),
            ("می آیم", "می‌آید"),
            ("میام", "می‌آید"),
            ("می یام", "می‌آید"),
            ("می کنم", "می‌کند"),
            ("میکنم", "می‌کند"),
            ("نمی کنم", "نمی‌کند"),
            ("نمیکنم", "نمی‌کند"),
            ("می خورم", "می‌خورد"),
            ("میخورم", "می‌خورد"),
            ("می نوشم", "می‌نوشد"),
            ("مینوشم", "می‌نوشد"),
            ("می خوانم", "می‌خواند"),
            ("میخوانم", "می‌خواند"),
            ("میخونم", "می‌خواند"),
            ("می خونم", "می‌خواند"),
            ("می بینم", "می‌بیند"),
            ("میبینم", "می‌بیند"),
            ("می شوم", "می‌شود"),
            ("میشوم", "می‌شود"),
            ("میشم", "می‌شود"),
            ("می شم", "می‌شود"),
            ("بخورم", "بخورد"),
            ("بخوانم", "بخواند"),
            ("بروم", "برود"),
            ("ببینم", "ببیند"),
            ("بگیرم", "بگیرد"),
            ("باشم", "باشد"),
            ("کنم", "کند"),
            ("هستم", "است"),
            ("نیستم", "نیست"),
            ("ندارم", "ندارد"),
            ("دارم", "دارد"),
            ("بودم", "بود"),
            ("داشتم", "داشت"),
            ("گفتم", "گفت"),
        ]
        var result = text
        for (firstPerson, thirdPerson) in replacements where result.contains(firstPerson) {
            result = result.replacingOccurrences(of: firstPerson, with: thirdPerson)
        }
        return result
    }

    private static func persianSentence(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("؟") || trimmed.hasSuffix("?") {
            return trimmed
        }
        return trimmed + "."
    }

    /// Finglish preference/decision statements written in Latin letters.
    private static func finglishFact(_ raw: String) -> String? {
        let fact = cleanFact(raw)
        let lower = fact.lowercased()
        let prefixes = ["man ", "tasmim ", "az in be ", "tarjih ", "tarjeeh "]
        guard prefixes.contains(where: { lower.hasPrefix($0) }) else { return nil }

        if let groups = firstGroups(
            pattern: #"^(?:man\s+)?(.+?)\s+(?:ro|ra)\s+be\s+(.+?)\s+(?:tarjih|tarjeeh)\s+(?:midam|midaham|mikonam|mikham)$"#,
            in: fact
        ), groups.count == 2 {
            let first = groups[0].trimmingCharacters(in: .whitespaces)
            let second = groups[1].trimmingCharacters(in: .whitespaces)
            guard !first.isEmpty, !second.isEmpty else { return nil }
            return sentence("The user prefers \(first) to \(second)")
        }
        if let groups = firstGroups(
            pattern: #"^(?:man\s+)?(.+?)\s+(?:ro|ra)\s+(?:tarjih|tarjeeh)\s+(?:midam|midaham|mikonam|mikham)$"#,
            in: fact
        ), let first = groups.first {
            let value = first.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return nil }
            return sentence("The user prefers \(value)")
        }
        if let groups = firstGroups(
            pattern: #"^(?:man\s+)?(.+?)\s+(?:ro|ra)?\s*dust\s+(daram|nadaram)$"#,
            in: fact
        ), groups.count == 2 {
            let value = groups[0].trimmingCharacters(in: .whitespaces)
            let verb = groups[1].lowercased()
            guard !value.isEmpty else { return nil }
            return sentence(verb == "nadaram" ? "The user does not like \(value)" : "The user likes \(value)")
        }
        if let remainder = droppingPrefix(fact, ["tasmim gereftam ke ", "man tasmim gereftam ke ", "tasmim gereftam to ", "man tasmim gereftam to ", "tasmim gereftam ", "man tasmim gereftam "]) {
            let isThat = lower.contains("gereftam ke ")
            let cleaned = remainder.trimmingCharacters(in: CharacterSet(charactersIn: " ,،:;-\t"))
            guard !cleaned.isEmpty else { return nil }
            return sentence(isThat ? "The user decided that \(cleaned)" : "The user decided to \(cleaned)")
        }
        if let groups = firstGroups(
            pattern: #"^(?:az\s+in\s+be\s+(?:b|ba)ad|az\s+in\s+be\s+bad)\s*,?\s+(.+)$"#,
            in: fact
        ), let first = groups.first {
            var plan = first.trimmingCharacters(in: CharacterSet(charactersIn: " ,،:;-\t"))
            if plan.lowercased().hasPrefix("man ") {
                plan = String(plan.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
            guard !plan.isEmpty else { return nil }
            return sentence("The user's plan from now on: \(plan)")
        }
        if let groups = firstGroups(pattern: #"^man\s+(.+?)\s+hastam$"#, in: fact), let first = groups.first {
            let value = first.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return nil }
            return sentence("The user is \(value)")
        }
        return nil
    }

    private static func droppingPrefix(_ text: String, _ prefixes: [String]) -> String? {
        let lower = text.lowercased()
        for prefix in prefixes where lower.hasPrefix(prefix) {
            let remainder = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty { return remainder }
        }
        return nil
    }

    private static func sentence(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("?") {
            return trimmed
        }
        return trimmed + "."
    }

    private static func persianNameFact(_ raw: String) -> String? {
        let fact = cleanFact(raw)
        if let value = firstGroup(pattern: #"^اسمم\s+(.+?)\s+(?:هست|است|ه)$"#, in: fact) {
            return cleanedName(value).map { "The user's name is \($0)." }
        }
        if let value = firstGroup(pattern: #"^اسم من\s+(.+?)\s+(?:هست|است|ه)$"#, in: fact) {
            return cleanedName(value).map { "The user's name is \($0)." }
        }
        return nil
    }

    // MARK: - Helpers

    private static func stripLeadingFillers(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fillers = ["hey steve", "hi steve", "ok steve", "okay steve", "steve", "please", "pls", "hey", "ok", "okay", "لطفا", "لطفاً"]
        var changed = true
        while changed {
            changed = false
            let lower = result.lowercased()
            for filler in fillers {
                if lower.hasPrefix(filler + " ") || lower.hasPrefix(filler + ",") || lower.hasPrefix(filler + "،") {
                    result = String(result.dropFirst(filler.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?:;،"))
                    changed = true
                    break
                }
            }
        }
        return result
    }

    private static func cleanFact(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\"'“”‘’.,!?؟:;،"))
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func cleanedName(_ raw: String) -> String? {
        var value = cleanFact(raw)
        for suffix in [" is my name", " هست", " است"] where value.lowercased().hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        guard value.count >= 1, value.count <= 60, value.split(separator: " ").count <= 5 else { return nil }
        return value
    }

    private static func dropPrefix(_ text: String, options: [String]) -> String {
        let lower = text.lowercased()
        for option in options where lower.hasPrefix(option) {
            return String(text.dropFirst(option.count)).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    private static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func firstGroup(pattern: String, in text: String) -> String? {
        firstGroups(pattern: pattern, in: text)?.first
    }

    private static func firstGroups(pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1 else { return nil }
        var groups: [String] = []
        for index in 1..<match.numberOfRanges {
            guard let groupRange = Range(match.range(at: index), in: text) else { continue }
            groups.append(String(text[groupRange]))
        }
        return groups
    }
}
