import Foundation

/// Recognizes simple direct device commands so they work even when a small
/// on-device model answers with instructions instead of calling a tool.
public enum DirectCommandParser {
    /// Returns the app name, bundle identifier, or link to open, or `nil` when
    /// the text is not a direct "open" command.
    public static func openAppTarget(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !isQuestionOrExplanation(trimmed) else { return nil }
        if let english = englishTarget(from: trimmed) {
            return normalize(english)
        }
        if let persian = persianTarget(from: trimmed) {
            return normalize(persian)
        }
        return nil
    }

    // MARK: - English

    private static let englishVerbs = ["open", "launch", "start", "run", "bring up", "fire up"]

    private static func englishTarget(from text: String) -> String? {
        guard let match = firstMatch(
            pattern: #"^(?:open|launch|start|run|bring up|fire up)\s+(?:up\s+)?(?:the\s+|my\s+)?(.+)$"#,
            in: text
        ) else {
            return nil
        }
        return cleanTarget(match)
    }

    // MARK: - Persian and Finglish

    private static let persianVerbs = ["باز کن", "بازکن", "باز کنید"]

    private static func persianTarget(from text: String) -> String? {
        let normalizedText = normalizePersianLetters(text)
        let lower = normalizedText.lowercased()

        for verb in persianVerbs {
            guard let range = lower.range(of: verb) else { continue }
            let prefix = String(normalizedText[..<range.lowerBound])
            let suffix = String(normalizedText[range.upperBound...])
            let prefixTarget = targetBeforePersianVerb(prefix)
            if let prefixTarget {
                return prefixTarget
            }
            let suffixTarget = cleanTarget(suffix)
            if !suffixTarget.isEmpty {
                return suffixTarget
            }
        }

        // Finglish: "chrome ro baz kon", "baz kon chrome", "open kon chrome".
        if let match = firstMatch(
            pattern: #"^(.+?)\s+(?:ro|ra|o)\s+(?:baz|open)\s+kon\b"#,
            in: normalizedText
        ) {
            return cleanTarget(match)
        }
        if let match = firstMatch(
            pattern: #"^(?:baz|open)\s+kon\s+(.+)$"#,
            in: normalizedText
        ) {
            return cleanTarget(match)
        }
        return nil
    }

    private static func targetBeforePersianVerb(_ prefix: String) -> String? {
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let separators = [" رو ", " را ", " رو", " را"]
        for separator in separators {
            if let range = trimmed.range(of: separator, options: [.caseInsensitive, .backwards]) {
                let candidate = cleanTarget(String(trimmed[..<range.lowerBound]))
                if !candidate.isEmpty { return candidate }
            }
        }
        return nil
    }

    // MARK: - Cleanup

    private static func cleanTarget(_ raw: String) -> String {
        var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        target = target.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’.,!?؟:;،"))
        let trailing = [" for me", " please", " pls", " now", " right now", " برام", " لطفا", " لطفاً"]
        var changed = true
        while changed {
            changed = false
            let lower = target.lowercased()
            for suffix in trailing where lower.hasSuffix(suffix) {
                target = String(target.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
        }
        let lower = target.lowercased()
        for suffix in [" app", " application", " اپ"] where lower.hasSuffix(suffix) && target.count > suffix.count {
            target = String(target.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return target
    }

    private static let genericTargets: Set<String> = [
        "it", "this", "that", "something", "anything", "stuff", "things",
        "یه چیزی", "چیزی", "اون", "این",
    ]

    private static func normalize(_ raw: String) -> String? {
        let target = cleanTarget(stripLeadingFillers(cleanTarget(raw)))
        guard !target.isEmpty, target.count <= 80 else { return nil }
        let words = target.split(whereSeparator: \.isWhitespace)
        guard words.count <= 6 else { return nil }
        let lower = target.lowercased()
        guard !genericTargets.contains(lower) else { return nil }
        if let mapped = appAliases[lower] {
            return mapped
        }
        return target
    }

    private static let appAliases: [String: String] = [
        "chrome": "Google Chrome",
        "google chrome": "Google Chrome",
        "کروم": "Google Chrome",
        "گوگل کروم": "Google Chrome",
        "گوگل‌کروم": "Google Chrome",
        "safari": "Safari",
        "سافاری": "Safari",
        "firefox": "Firefox",
        "فایرفاکس": "Firefox",
        "telegram": "Telegram",
        "تلگرام": "Telegram",
        "whatsapp": "WhatsApp",
        "واتساپ": "WhatsApp",
        "واتس آپ": "WhatsApp",
        "spotify": "Spotify",
        "اسپاتیفای": "Spotify",
        "notes": "Notes",
        "نوتس": "Notes",
        "یادداشت": "Notes",
        "یادداشت‌ها": "Notes",
        "calendar": "Calendar",
        "تقویم": "Calendar",
        "mail": "Mail",
        "email": "Mail",
        "میل": "Mail",
        "ایمیل": "Mail",
        "messages": "Messages",
        "پیام": "Messages",
        "پیام‌ها": "Messages",
        "پیامها": "Messages",
        "system settings": "System Settings",
        "settings": "System Settings",
        "تنظیمات": "System Settings",
        "maps": "Maps",
        "نقشه": "Maps",
        "مپ": "Maps",
        "music": "Music",
        "موسیقی": "Music",
        "موزیک": "Music",
        "photos": "Photos",
        "عکس": "Photos",
        "عکس‌ها": "Photos",
        "عکسها": "Photos",
        "calculator": "Calculator",
        "ماشین‌حساب": "Calculator",
        "ماشین حساب": "Calculator",
        "terminal": "Terminal",
        "ترمینال": "Terminal",
        "visual studio code": "Visual Studio Code",
        "vs code": "Visual Studio Code",
        "vscode": "Visual Studio Code",
        "browser": "Safari",
        "مرورگر": "Safari",
    ]

    // MARK: - Guards and helpers

    private static func isQuestionOrExplanation(_ text: String) -> Bool {
        let lower = normalizePersianLetters(text).lowercased()
        let blockedPrefixes = [
            "how ", "how?", "why ", "what ", "when ", "where ", "who ", "which ",
            "explain", "tell me", "show me", "can i ", "could i ", "do you know",
            "چطور", "چگونه", "چرا", "چیه", "چیست", "چطوری", "کجا",
            "chetor", "chetori", "chejori", "chera", "chiye",
        ]
        if blockedPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return true
        }
        let blockedPhrases = [" how to ", " how do i ", " how can i ", "چطور ", "چگونه "]
        return blockedPhrases.contains(where: { lower.contains($0) })
    }

    private static func normalizePersianLetters(_ text: String) -> String {
        text
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
    }

    /// Strips a leading wake name and polite filler, returning the remainder.
    private static func stripLeadingFillers(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fillers = [
            "hey steve", "hi steve", "ok steve", "okay steve", "steve",
            "please", "pls", "plz", "can you", "could you", "would you", "will you",
            "can u", "could u", "i want you to", "i need you to", "go ahead and",
            "hey", "ok", "okay",
            "هی استیو", "استیو", "لطفا", "لطفاً", "میشه", "می‌تونی", "میتونی", "برام",
            "lotfan", "mishe", "mitooni", "baram",
        ]
        var changed = true
        var rounds = 0
        while changed, rounds < 5 {
            changed = false
            rounds += 1
            let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?:;"))
            let lower = trimmed.lowercased()
            for filler in fillers {
                if lower == filler {
                    return ""
                }
                if lower.hasPrefix(filler + " ") || lower.hasPrefix(filler + ",") || lower.hasPrefix(filler + "،") {
                    result = String(trimmed.dropFirst(filler.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?:;،"))
                    changed = true
                    break
                }
            }
        }
        return result
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        let stripped = stripLeadingFillers(text)
        guard !stripped.isEmpty else { return nil }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)
        guard let match = regex.firstMatch(in: stripped, options: [], range: range),
              match.numberOfRanges > 1,
              let targetRange = Range(match.range(at: 1), in: stripped) else {
            return nil
        }
        return String(stripped[targetRange])
    }
}
