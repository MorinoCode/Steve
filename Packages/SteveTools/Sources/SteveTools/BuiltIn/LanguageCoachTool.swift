import Foundation
import SteveCore

/// Saved practice progress for Steve's English coach.
public struct LanguageCoachProgress: Codable, Hashable, Sendable {
    public var level: String
    public var sessionsStarted: Int
    public var checks: Int
    public var cleanChecks: Int
    public var corrections: Int
    public var lastPrompt: String?
    public var updatedAt: Date

    public init(
        level: String = "beginner",
        sessionsStarted: Int = 0,
        checks: Int = 0,
        cleanChecks: Int = 0,
        corrections: Int = 0,
        lastPrompt: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.level = level
        self.sessionsStarted = sessionsStarted
        self.checks = checks
        self.cleanChecks = cleanChecks
        self.corrections = corrections
        self.lastPrompt = lastPrompt
        self.updatedAt = updatedAt
    }
}

/// Thread-safe local storage for English practice progress.
public final class LanguageCoachStore: @unchecked Sendable {
    public static let shared = LanguageCoachStore()

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let storageKey: String
    private var memoryProgress = LanguageCoachProgress()

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        storageKey: String = "steve.languageCoach.progress.v1"
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.storageKey = storageKey
    }

    public func load() -> LanguageCoachProgress {
        lock.lock()
        defer { lock.unlock() }
        if let defaults {
            guard let data = defaults.data(forKey: storageKey),
                  let decoded = try? JSONDecoder().decode(LanguageCoachProgress.self, from: data) else {
                return LanguageCoachProgress()
            }
            return decoded
        }
        return memoryProgress
    }

    public func save(_ progress: LanguageCoachProgress) {
        lock.lock()
        if let defaults {
            if let data = try? JSONEncoder().encode(progress) {
                defaults.set(data, forKey: storageKey)
            }
        } else {
            memoryProgress = progress
        }
        lock.unlock()
    }

    @discardableResult
    public func update(_ change: (inout LanguageCoachProgress) -> Void) -> LanguageCoachProgress {
        lock.lock()
        var progress: LanguageCoachProgress
        if let defaults, let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(LanguageCoachProgress.self, from: data) {
            progress = decoded
        } else if defaults == nil {
            progress = memoryProgress
        } else {
            progress = LanguageCoachProgress()
        }
        change(&progress)
        progress.updatedAt = Date()
        if let defaults {
            if let data = try? JSONEncoder().encode(progress) {
                defaults.set(data, forKey: storageKey)
            }
        } else {
            memoryProgress = progress
        }
        lock.unlock()
        return progress
    }

    public func reset() {
        lock.lock()
        if let defaults {
            defaults.removeObject(forKey: storageKey)
        } else {
            memoryProgress = LanguageCoachProgress()
        }
        lock.unlock()
    }
}

/// One suggested improvement to the learner's English.
public struct EnglishCoachCorrection: Hashable, Sendable {
    public var suggestion: String
    public var explanation: String

    public init(suggestion: String, explanation: String) {
        self.suggestion = suggestion
        self.explanation = explanation
    }
}

/// Result of checking one piece of learner English.
public struct EnglishCoachReview: Hashable, Sendable {
    public var original: String
    public var corrected: String
    public var corrections: [EnglishCoachCorrection]

    public var changed: Bool { original != corrected }

    public init(original: String, corrected: String, corrections: [EnglishCoachCorrection]) {
        self.original = original
        self.corrected = corrected
        self.corrections = corrections
    }
}

/// Deterministic, offline correction rules for common English learner errors.
/// This is a practice aid, not a full grammar checker; it focuses on frequent,
/// explainable mistakes and never calls the network.
public enum EnglishCoachCorrections {
    private static let irregularPast: [String: String] = [
        "went": "go", "saw": "see", "ate": "eat", "came": "come", "took": "take",
        "made": "make", "said": "say", "got": "get", "bought": "buy", "thought": "think",
        "wrote": "write", "spoke": "speak", "ran": "run", "gave": "give", "knew": "know",
    ]

    private static let thirdPerson: [String: String] = [
        "go": "goes", "do": "does", "have": "has", "study": "studies", "try": "tries",
        "watch": "watches", "wash": "washes", "teach": "teaches", "fix": "fixes",
        "say": "says",
    ]

    private static let thirdPersonVerbs: Set<String> = [
        "go", "do", "have", "study", "try", "watch", "wash", "teach", "fix", "say",
        "like", "want", "need", "work", "live", "play", "eat", "take", "make",
        "come", "see", "know", "think", "speak", "read", "write", "use", "prefer",
        "enjoy", "love", "hate", "start", "finish", "help", "call", "get",
    ]

    private static let uncountablePlurals: [String: String] = [
        "informations": "information", "advices": "advice", "furnitures": "furniture",
        "equipments": "equipment", "homeworks": "homework", "researches": "research",
        "knowledges": "knowledge", "peoples": "people", "moneys": "money",
        "softwares": "software", "luggages": "luggage",
    ]

    private static let vowelExceptions: Set<String> = [
        "university", "universities", "user", "users", "useful", "uniform", "uniforms",
        "european", "one", "unique", "usual", "usual", "ukulele", "utility",
    ]

    private static let silentH: Set<String> = [
        "hour", "hours", "honest", "honor", "honour", "heir", "heirs",
    ]

    /// Checks text, applies clear corrections, and returns an explanation for
    /// each change. The original text is kept in `EnglishCoachReview.original`.
    public static func review(_ raw: String) -> EnglishCoachReview {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else {
            return EnglishCoachReview(original: "", corrected: "", corrections: [])
        }
        var text = original
        var corrections: [EnglishCoachCorrection] = []

        func apply(
            pattern: String,
            explanation: String,
            options: NSRegularExpression.Options = [.caseInsensitive],
            transform: (NSTextCheckingResult, String) -> String?
        ) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text))
            guard !matches.isEmpty else { return }
            var updated = text
            for match in matches.reversed() {
                guard let range = Range(match.range, in: updated) else { continue }
                let current = String(updated[range])
                guard let replacement = transform(match, text) else { continue }
                guard replacement != current else { continue }
                updated.replaceSubrange(range, with: replacement)
            }
            if updated != text {
                text = updated
                corrections.append(EnglishCoachCorrection(suggestion: text, explanation: explanation))
            }
        }

        // "i" as a standalone pronoun is always capitalized.
        apply(
            pattern: #"\bi\b"#,
            explanation: "Capitalize the pronoun “I”.",
            options: []
        ) { _, _ in "I" }

        // "I have 20 years old" -> "I am 20 years old".
        apply(
            pattern: #"\b(I)\s+have\s+(\d+)\s+years?\s+old\b"#,
            explanation: "Talk about age with “I am … years old”, not “I have … years old”."
        ) { match, source in
            let ns = source as NSString
            return "\(ns.substring(with: match.range(at: 1))) am \(ns.substring(with: match.range(at: 2))) years old"
        }

        // "I am agree" -> "I agree".
        apply(
            pattern: #"\b(I)\s+am\s+(not\s+)?agree\b"#,
            explanation: "Use “I agree” or “I do not agree”; “agree” is a verb, so it does not need “am”."
        ) { match, source in
            let ns = source as NSString
            let subject = ns.substring(with: match.range(at: 1))
            let negative = match.range(at: 2).location == NSNotFound ? "" : "do not "
            return "\(subject) \(negative)agree"
        }

        // After did/didn't, use the base verb instead of the past form.
        if let regex = try? NSRegularExpression(
            pattern: #"\b((?:he|she|it|i|you|we|they)\s+(?:didn't|did not|doesn't|does not|don't|do not)\s+)([a-z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text))
            var updated = text
            var changed = false
            for match in matches.reversed() {
                guard let fullRange = Range(match.range, in: updated),
                      let verbRange = Range(match.range(at: 2), in: updated) else { continue }
                let verb = String(updated[verbRange]).lowercased()
                guard let base = irregularPast[verb] else { continue }
                updated.replaceSubrange(verbRange, with: base)
                _ = fullRange
                changed = true
            }
            if changed, updated != text {
                text = updated
                corrections.append(
                    EnglishCoachCorrection(suggestion: text, explanation: "Use the base verb after did/didn't or does/doesn't, for example “didn't go”.")
                )
            }
        }

        // Third-person singular present: "he go" -> "he goes".
        if let regex = try? NSRegularExpression(
            pattern: #"\b(he|she|it)\s+([a-z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text))
            var updated = text
            var changed = false
            for match in matches.reversed() {
                guard let verbRange = Range(match.range(at: 2), in: updated),
                      let subjectRange = Range(match.range(at: 1), in: updated) else { continue }
                let subject = String(updated[subjectRange])
                let verb = String(updated[verbRange]).lowercased()
                guard thirdPersonVerbs.contains(verb) else { continue }
                let conjugated = thirdPerson[verb] ?? (verb.hasSuffix("s") ? verb : verb + "s")
                let replacement = "\(subject) \(conjugated)"
                if let fullRange = Range(match.range, in: updated), String(updated[fullRange]) != replacement {
                    updated.replaceSubrange(fullRange, with: replacement)
                    changed = true
                }
            }
            if changed, updated != text {
                text = updated
                corrections.append(
                    EnglishCoachCorrection(suggestion: text, explanation: "With he, she, or it in the present simple, add -s to the verb: “he goes”, “she likes”.")
                )
            }
        }

        // Double comparatives/superlatives.
        apply(
            pattern: #"\b(more\s+better|most\s+best|more\s+easier|most\s+easiest)\b"#,
            explanation: "Do not use “more” or “most” with a comparative or superlative form: say “better” or “best”."
        ) { match, source in
            let value = (source as NSString).substring(with: match.range).lowercased()
            if value.hasPrefix("more") { return value.contains("easier") ? "easier" : "better" }
            return value.contains("easiest") ? "easiest" : "best"
        }

        apply(
            pattern: #"\bdiscuss\s+about\b"#,
            explanation: "“Discuss” takes a direct object: say “discuss the plan”, not “discuss about the plan”."
        ) { _, _ in "discuss" }

        // Common uncountable nouns and irregular plurals.
        if let regex = try? NSRegularExpression(pattern: #"\b([a-z]+)\b"#, options: [.caseInsensitive]) {
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text))
            var updated = text
            var changed = false
            for match in matches.reversed() {
                guard let range = Range(match.range, in: updated) else { continue }
                let word = String(updated[range])
                guard let replacement = uncountablePlurals[word.lowercased()] else { continue }
                let cased = word.first?.isUppercase == true ? replacement.prefix(1).uppercased() + replacement.dropFirst() : replacement
                updated.replaceSubrange(range, with: cased)
                changed = true
            }
            if changed, updated != text {
                text = updated
                corrections.append(
                    EnglishCoachCorrection(suggestion: text, explanation: "Use the correct uncountable or irregular form: “information”, “advice”, “people”, and “homework” do not take -s.")
                )
            }
        }

        // "I very like" -> "I really like".
        apply(
            pattern: #"\bvery\s+(like|love|enjoy|want|need)\b"#,
            explanation: "Use “really” before a verb: “I really like it”, not “I very like it”."
        ) { match, source in
            let verb = (source as NSString).substring(with: match.range(at: 1))
            return "really \(verb)"
        }

        // a/an from the following word's first sound.
        if let regex = try? NSRegularExpression(pattern: #"\b(a|an)\s+([A-Za-z][A-Za-z'-]*)\b"#, options: [.caseInsensitive]) {
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text))
            var updated = text
            var changed = false
            for match in matches.reversed() {
                guard let articleRange = Range(match.range(at: 1), in: updated),
                      let wordRange = Range(match.range(at: 2), in: updated) else { continue }
                let article = String(updated[articleRange])
                let articleLower = article.lowercased()
                let word = String(updated[wordRange])
                let wordLower = word.lowercased()
                let needsAn: Bool
                if silentH.contains(wordLower) {
                    needsAn = true
                } else if vowelExceptions.contains(wordLower) {
                    needsAn = false
                } else if let first = wordLower.first, "aeiou".contains(first) {
                    needsAn = true
                } else {
                    needsAn = false
                }
                let desired = needsAn ? "an" : "a"
                guard articleLower != desired else { continue }
                let cased = article.first?.isUppercase == true
                    ? desired.prefix(1).uppercased() + desired.dropFirst()
                    : desired
                updated.replaceSubrange(articleRange, with: cased)
                changed = true
            }
            if changed, updated != text {
                text = updated
                corrections.append(
                    EnglishCoachCorrection(suggestion: text, explanation: "Use “an” before a vowel sound (“an apple”, “an hour”) and “a” before a consonant sound (“a book”, “a university”).")
                )
            }
        }

        // Clean spacing around punctuation and repeated spaces.
        let cleanedSpacing = text
            .replacingOccurrences(of: #"\s+([,.!?;:])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanedSpacing != text {
            text = cleanedSpacing
            corrections.append(
                EnglishCoachCorrection(suggestion: text, explanation: "Remove extra spaces and do not put a space before punctuation.")
            )
        }

        // Start with a capital letter.
        if let first = text.first, first.isLetter, first.isLowercase {
            text = first.uppercased() + text.dropFirst()
            corrections.append(
                EnglishCoachCorrection(suggestion: text, explanation: "Start a sentence with a capital letter.")
            )
        }

        // End with punctuation.
        if let last = text.last, !".!?…".contains(last) {
            text += "."
            corrections.append(
                EnglishCoachCorrection(suggestion: text, explanation: "End a full sentence with a period, question mark, or exclamation mark.")
            )
        }

        return EnglishCoachReview(original: original, corrected: text, corrections: corrections)
    }
}

/// English practice coach: gives a short speaking prompt, checks written
/// answers offline, shares a tip, and reports saved progress.
public struct LanguageCoachTool: SteveTool {
    public let id = "language_coach"
    public let name = "language_coach"
    public let description = "Help the user practice English. Actions: start (level: beginner, intermediate, or advanced; returns a short speaking or writing prompt), check (text: reviews the user's English and explains clear corrections), tip (returns a practical English tip), progress (shows saved practice progress). Use when the user asks to practice English, wants an English lesson, asks Steve to check their English, or asks for an English tip."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["start", "check", "tip", "progress"]
                ),
                "level": .string(
                    "Practice level for start.",
                    enumValues: ["beginner", "intermediate", "advanced"]
                ),
                "text": .string("English text to review for check."),
            ],
            required: ["action"]
        )
    }

    private static let prompts: [String: [String]] = [
        "beginner": [
            "Introduce yourself in three short sentences. Say your name, where you live, and one thing you like.",
            "Describe your room in four short sentences. Use “there is” and “there are”.",
            "Talk about your favorite food. Say what it is, when you eat it, and why you like it.",
        ],
        "intermediate": [
            "Describe your morning routine in the present simple tense, using at least four sentences.",
            "Tell me about a place you visited. Use the past tense and say what you did there.",
            "Compare two apps you use. Use “better than” and “more useful than”.",
        ],
        "advanced": [
            "Explain a decision you made recently and why you made it. Use past tense and at least one reason.",
            "Describe a problem in your city and suggest one realistic solution in five sentences.",
            "Talk about a skill you want to learn. Explain why it matters and how you would practice it.",
        ],
    ]

    private static let tips: [String] = [
        "In the present simple, add -s for he, she, and it: “she works”, “he goes”, “it sounds good”.",
        "Use “I am … years old” for age. “I have 20 years old” is a common direct translation.",
        "Use “a” before a consonant sound and “an” before a vowel sound: “a book”, “an apple”, “an hour”.",
        "After did or didn't, use the base verb: “I didn't go”, not “I didn't went”.",
        "Uncountable nouns do not take -s: “information”, “advice”, “homework”, “furniture”.",
        "Start sentences with a capital letter and finish them with punctuation. It makes speaking pauses easier to follow.",
    ]

    private let store: LanguageCoachStore

    public init(store: LanguageCoachStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "start":
            return start(arguments)
        case "check":
            return check(arguments)
        case "tip":
            return tip()
        case "progress":
            return progress()
        default:
            return .failure("Unknown language coach action '\(action)'. Use start, check, tip, or progress.")
        }
    }

    private func start(_ arguments: [String: SendableValue]) -> ToolOutput {
        let requested = (arguments.optionalString("level") ?? "beginner").lowercased()
        let level = Self.prompts.keys.contains(requested) ? requested : "beginner"
        let progress = store.update { progress in
            progress.sessionsStarted += 1
            progress.level = level
        }
        let bank = Self.prompts[level] ?? Self.prompts["beginner"] ?? []
        let index = max(0, progress.sessionsStarted - 1) % max(1, bank.count)
        let prompt = bank.isEmpty ? "Tell me about your day in three sentences." : bank[index]
        store.update { progress in
            progress.lastPrompt = prompt
        }
        return .success(
            "Let's practice \(level) English. \(prompt) Write or say your answer, then ask me to check it.",
            metadata: [
                "level": level,
                "prompt": prompt,
                "sessionsStarted": String(progress.sessionsStarted),
            ]
        )
    }

    private func check(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let text = arguments.optionalString("text") else {
            return .failure("Say or type the English sentence you want me to check.")
        }
        guard text.count <= 4000 else {
            return .failure("That text is too long to check at once. Keep it under 4000 characters.")
        }
        let review = EnglishCoachCorrections.review(text)
        guard !review.original.isEmpty else {
            return .failure("Say or type the English sentence you want me to check.")
        }
        let progress = store.update { progress in
            progress.checks += 1
            if !review.changed {
                progress.cleanChecks += 1
            }
            progress.corrections += review.corrections.count
        }

        if !review.changed {
            return .success(
                "That sounds natural. No corrections needed: “\(review.corrected)”",
                metadata: [
                    "changed": "false",
                    "corrected": review.corrected,
                    "issues": "0",
                    "checks": String(progress.checks),
                    "cleanChecks": String(progress.cleanChecks),
                ]
            )
        }

        var lines = ["A more natural version: “\(review.corrected)”", "Notes:"]
        for correction in review.corrections {
            lines.append("• \(correction.explanation)")
        }
        lines.append("Try reading the corrected sentence aloud once.")
        return .success(
            lines.joined(separator: "\n"),
            metadata: [
                "changed": "true",
                "corrected": review.corrected,
                "issues": String(review.corrections.count),
                "checks": String(progress.checks),
                "cleanChecks": String(progress.cleanChecks),
                "corrections": String(progress.corrections),
            ]
        )
    }

    private func tip() -> ToolOutput {
        let progress = store.load()
        let index = progress.checks % max(1, Self.tips.count)
        let tip = Self.tips[index]
        store.update { progress in
            progress.updatedAt = Date()
        }
        return .success(
            "English tip: \(tip)",
            metadata: [
                "tip": tip,
                "index": String(index),
                "count": String(Self.tips.count),
            ]
        )
    }

    private func progress() -> ToolOutput {
        let progress = store.load()
        let cleanRate: Int
        if progress.checks > 0 {
            cleanRate = Int((Double(progress.cleanChecks) / Double(progress.checks) * 100).rounded())
        } else {
            cleanRate = 0
        }
        let content = """
        English practice progress:
        • Level: \(progress.level)
        • Practice sessions: \(progress.sessionsStarted)
        • Sentences checked: \(progress.checks)
        • Clean sentences: \(progress.cleanChecks) (\(cleanRate)%)
        • Corrections suggested: \(progress.corrections)
        """
        return .success(content, metadata: [
            "level": progress.level,
            "sessionsStarted": String(progress.sessionsStarted),
            "checks": String(progress.checks),
            "cleanChecks": String(progress.cleanChecks),
            "corrections": String(progress.corrections),
            "cleanRate": String(cleanRate),
        ])
    }
}
