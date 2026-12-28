import Foundation

/// Language style of a user message or reply.
public enum ConversationLanguage: String, Sendable, Equatable, CaseIterable {
    case english
    case persian
    case finglish
}

/// User-selectable spoken language for speech recognition.
public enum SpeechLanguage: String, Codable, CaseIterable, Sendable, Identifiable {
    case english
    case persian
    case arabic
    case turkish
    case urdu
    case russian
    case chinese

    public var id: String { rawValue }

    public var localeIdentifier: String {
        switch self {
        case .english: return "en-US"
        case .persian: return "fa-IR"
        case .arabic: return "ar-SA"
        case .turkish: return "tr-TR"
        case .urdu: return "ur-PK"
        case .russian: return "ru-RU"
        case .chinese: return "zh-CN"
        }
    }

    public var title: String {
        switch self {
        case .english: return "English (US)"
        case .persian: return "فارسی (Persian)"
        case .arabic: return "العربية (Arabic)"
        case .turkish: return "Türkçe (Turkish)"
        case .urdu: return "اردو (Urdu)"
        case .russian: return "Русский (Russian)"
        case .chinese: return "中文 (Chinese)"
        }
    }
}

/// Detects Persian script and simple Finglish (Persian written with Latin
/// letters) so Steve can answer in the same language.
public enum LanguageDetector {
    /// True when the text contains Arabic/Persian script characters.
    public static func containsPersianScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let value = scalar.value
            return (0x0600...0x06FF).contains(value)
                || (0x0750...0x077F).contains(value)
                || (0xFB50...0xFDFF).contains(value)
                || (0xFE70...0xFEFF).contains(value)
        }
    }

    /// Tokens that are common in Finglish. Weak tokens also appear in English,
    /// so detection needs at least one strong marker or several weak ones.
    private static let strongFinglishMarkers: Set<String> = [
        "baz", "kon", "konam", "mikonam", "mikham", "mikhay", "lotfan", "salam",
        "chetori", "chejori", "chera", "yadet", "baram", "baraye", "farda",
        "emrooz", "emruz", "mishe", "mitooni", "mitoni", "begoo", "begu",
        "nist", "hastam", "khodet", "kheili", "daghi", "mamnoon", "mersi",
        "amo", "pesar", "dokhtar", "bikhial", "hanoz", "alan", "inja", "oonja",
        "chand", "chande", "barabar", "hasel",
        "kojast", "koja", "kodam", "kodum", "chist", "chiye", "chie", "chera",
        "paytakht", "faranse", "alemani", "engelestan", "ashegh", "zendegi", "ketab",
        "bebakhshid", "khodafez",
    ]

    private static let weakFinglishMarkers: Set<String> = [
        "ro", "ra", "man", "to", "az", "be", "dar", "ke", "va", "ya", "chi",
        "in", "oon", "un", "ino", "oono", "esh", "ir", "tash", "vase", "bara",
    ]

    private static let contractedMarkers = ["bazkon", "bazkonam", "mikonam", "mikham"]

    /// Classifies text into English, Persian (Persian script), or Finglish.
    public static func detect(_ text: String) -> ConversationLanguage {
        if containsPersianScript(text) { return .persian }
        let lower = text.lowercased()
        let tokens = lower
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        guard !tokens.isEmpty else { return .english }
        if tokens.contains(where: { contractedMarkers.contains($0) }) {
            return .finglish
        }
        var strong = 0
        var weak = 0
        for token in tokens {
            if strongFinglishMarkers.contains(token) { strong += 1 }
            else if weakFinglishMarkers.contains(token) { weak += 1 }
        }
        if strong >= 1 { return .finglish }
        if weak >= 3 { return .finglish }
        return .english
    }

    /// Short system prompt used for Persian and Finglish replies. Small local
    /// models lose factual accuracy and language control with long prompts, so
    /// this stays to a few short sentences.
    public static func persianSystemPrompt(for language: ConversationLanguage) -> String {
        // Deliberately one short sentence: longer Persian prompts caused small
        // local models (including Qwen3 4B) to drift or invent facts.
        "فقط به زبان فارسی روان، طبیعی و کوتاه جواب بده."
    }
}
