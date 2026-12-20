import Foundation

/// Helpers for cleaning Persian text and measuring its script content.
public enum PersianText {
    /// Normalizes Arabic letter variants to Persian, converts Arabic-Indic
    /// digits to Persian digits, and removes diacritics, tatweel, and bidi
    /// controls so the text is clean for display and speech. Keeps ZWNJ.
    public static func normalize(_ raw: String) -> String {
        var output = String.UnicodeScalarView()
        output.reserveCapacity(raw.unicodeScalars.count)
        var lastWasSpace = false
        for scalar in raw.unicodeScalars {
            let value = scalar.value
            // Arabic diacritics (harakat), superscript alef, tatweel, bidi marks, BOM.
            if (0x064B...0x065F).contains(value)
                || value == 0x0670
                || value == 0x0640
                || value == 0x200E
                || value == 0x200F
                || (0x202A...0x202E).contains(value)
                || (0x2066...0x2069).contains(value)
                || value == 0xFEFF {
                continue
            }
            let mappedValue: UInt32?
            switch value {
            case 0x064A, 0x0649, 0x0626:
                mappedValue = 0x06CC // Arabic yeh / alef maksura / hamza-on-yeh -> Persian yeh
            case 0x0643:
                mappedValue = 0x06A9 // Arabic kaf -> Persian keheh
            case 0x06C0:
                mappedValue = 0x0647 // heh with yeh above -> heh
            case 0x0660...0x0669:
                mappedValue = value - 0x0660 + 0x06F0 // Arabic-Indic digits -> Persian digits
            case 0x060C:
                mappedValue = 0x060C // Arabic comma (kept as is)
            default:
                mappedValue = nil
            }
            if let mappedValue, let mapped = UnicodeScalar(mappedValue) {
                output.append(mapped)
                lastWasSpace = false
            } else if value == 0x20 || value == 0x09 {
                if !lastWasSpace { output.append(" ") }
                lastWasSpace = true
            } else if value == 0x0A {
                output.append("\n")
                lastWasSpace = true
            } else {
                output.append(scalar)
                lastWasSpace = false
            }
        }
        var text = String(output)
        text = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Removes emoji and variation selectors from a reply so the text stays
    /// clean on screen and in speech.
    public static func removeEmoji(_ raw: String) -> String {
        let filtered = raw.unicodeScalars.filter { scalar in
            let value = scalar.value
            if scalar.properties.isEmojiPresentation { return false }
            if value == 0xFE0F || value == 0x200D { return false }
            if (0x1F000...0x1FAFF).contains(value) { return false }
            if (0x2600...0x27BF).contains(value) { return false }
            return true
        }
        var text = String(String.UnicodeScalarView(filtered))
        text = text.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #" +([.!?؟،؛:])"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Counts letters in the Arabic/Persian script blocks.
    public static func persianLetterCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { count, scalar in
            let value = scalar.value
            if (0x0621...0x063A).contains(value)
                || (0x0641...0x064A).contains(value)
                || (0x066E...0x066F).contains(value)
                || (0x0671...0x06D3).contains(value)
                || (0x06FA...0x06FF).contains(value) {
                return count + 1
            }
            return count
        }
    }

    /// Counts basic Latin letters.
    public static func latinLetterCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { count, scalar in
            let value = scalar.value
            if (0x0041...0x005A).contains(value) || (0x0061...0x007A).contains(value) {
                return count + 1
            }
            return count
        }
    }

    /// Counts CJK characters (a common sign that a small model switched language).
    public static func cjkCharacterCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { count, scalar in
            let value = scalar.value
            if (0x3040...0x30FF).contains(value)
                || (0x3400...0x4DBF).contains(value)
                || (0x4E00...0x9FFF).contains(value)
                || (0xAC00...0xD7AF).contains(value)
                || (0xF900...0xFAFF).contains(value) {
                return count + 1
            }
            return count
        }
    }
}

/// Checks whether a model reply is usable Persian text before it is shown or
/// spoken. A reply that fails is retried or replaced with a clear Persian fallback.
public enum ReplyLanguageGuard {
    public struct Validation: Sendable, Equatable {
        public let text: String
        public let isUsable: Bool

        public init(text: String, isUsable: Bool) {
            self.text = text
            self.isUsable = isUsable
        }
    }

    private static let terminalPunctuation: Set<Character> = [".", "!", "?", "؟", "…", "»", "\"", "'", ")", ":"]

    private static let leakedPromptMarkers = [
        "دستیار صوتی باحال", "همیشه خودت را استیو معرفی کن", "هرگز نام مدل یا شرکت سازنده",
        "از مارک‌داون، فهرست", "پاسخ‌هایت را فقط به زبان فارسی", "Language rule",
        "The user wrote in Persian", "The user wrote in Finglish",
        "نام مدل خودم", "نام مدل خود را",
    ]

    /// Normalizes the reply (including removing emoji) and rejects empty,
    /// mixed-language, mojibake, CJK, leaked-prompt, list-style, or heavily
    /// repeated output.
    public static func validatePersian(_ raw: String) -> Validation {
        let normalized = PersianText.removeEmoji(PersianText.normalize(raw))
        guard !normalized.isEmpty else {
            return Validation(text: normalized, isUsable: false)
        }
        if leakedPromptMarkers.contains(where: { normalized.contains($0) }) {
            return Validation(text: normalized, isUsable: false)
        }
        if normalized.count > 900 {
            return Validation(text: normalized, isUsable: false)
        }
        if normalized.contains("**") || normalized.contains("__")
            || normalized.contains("```") || normalized.contains("##") {
            return Validation(text: normalized, isUsable: false)
        }
        if normalized.count > 180, let last = normalized.last,
           !terminalPunctuation.contains(last) {
            // Long replies that stop mid-sentence were usually cut by the token cap.
            return Validation(text: normalized, isUsable: false)
        }
        if normalized.range(
            of: #"(?m)^\s*(?:[-*•]|\d{1,2}[.)])\s+"#,
            options: .regularExpression
        ) != nil {
            return Validation(text: normalized, isUsable: false)
        }
        if normalized.unicodeScalars.contains(where: { $0.value == 0xFFFD || $0.value == 0x0000 }) {
            return Validation(text: normalized, isUsable: false)
        }
        if PersianText.cjkCharacterCount(normalized) > 0 {
            return Validation(text: normalized, isUsable: false)
        }
        let persian = PersianText.persianLetterCount(normalized)
        let latin = PersianText.latinLetterCount(normalized)
        let isNumericAnswer = latin == 0
            && normalized.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
            && normalized.count <= 24
        if persian >= 2 {
            let letterTotal = persian + latin
            let persianShare = Double(persian) / Double(max(letterTotal, 1))
            guard persianShare >= 0.5 else {
                return Validation(text: normalized, isUsable: false)
            }
        } else if persian == 0 && !isNumericAnswer {
            return Validation(text: normalized, isUsable: false)
        } else if persian == 1 && latin > 0 {
            return Validation(text: normalized, isUsable: false)
        }
        if persian == 1 && !normalized.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }) {
            return Validation(text: normalized, isUsable: false)
        }
        guard !hasExcessiveRepetition(normalized) else {
            return Validation(text: normalized, isUsable: false)
        }
        return Validation(text: normalized, isUsable: true)
    }

    private static func hasExcessiveRepetition(_ text: String) -> Bool {
        var previous: Character?
        var run = 0
        for character in text {
            if character == previous {
                run += 1
                if run >= 6, character.isLetter || character.isNumber {
                    return true
                }
            } else {
                previous = character
                run = 1
            }
        }
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        var counts: [Substring: Int] = [:]
        for word in words where word.count >= 2 {
            let count = (counts[word] ?? 0) + 1
            counts[word] = count
            if count >= 5 { return true }
            // Small models sometimes loop on one word in a short reply.
            if count >= 3, words.count >= 4, word.count >= 3 { return true }
        }
        return false
    }
}
