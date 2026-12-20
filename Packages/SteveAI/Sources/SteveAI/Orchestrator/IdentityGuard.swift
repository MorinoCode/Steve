import Foundation
import SteveCore

/// Keeps the assistant identity fixed to Steve even when the underlying model
/// tries to answer with its own training name.
enum IdentityGuard {
    private static let otherNames = [
        "qwen", "llama", "alibaba", "tongyi", "deepseek", "mistral", "mixtral",
        "openai", "chatgpt", "gpt", "claude", "anthropic", "gemini", "google",
        "bard", "copilot", "gemma", "falcon", "phi-3", "phi3", "meta ai",
        "apple intelligence", "foundation models", "apple foundation",
    ]

    private static let englishTriggers = [
        "your name", "what are you called", "who are you", "do you have a name",
        "tell me your name", "what should i call you", "how are you called",
        "what model are you", "which model are you", "what ai are you",
        "which ai are you", "what kind of ai are you",
    ]

    private static let persianTriggers = [
        "اسمت", "اسم شما", "اسم تو", "اسمت", "نامت", "نام شما", "نام تو",
        "کی هستی", "کی هستید", "چه کسی هستی", "چه کسی هستید",
        "چه مدلی", "کدوم مدل", "چه هوشی",
    ]

    private static let transliteratedTriggers = [
        "esmet", "esm chi", "esmchu", "esm chie", "ki hasti",
    ]

    /// True when the user is asking for the assistant's name, identity, or model.
    static func isIdentityQuestion(_ text: String) -> Bool {
        let normalized = normalize(text)
        if englishTriggers.contains(where: { normalized.contains($0) }) { return true }
        if persianTriggers.contains(where: { normalized.contains($0) }) { return true }
        if transliteratedTriggers.contains(where: { normalized.contains($0) }) { return true }
        if normalized.contains("are you") || normalized.contains("you are") {
            if otherNames.contains(where: { normalized.contains($0) }) { return true }
        }
        return false
    }

    /// Ensures an identity answer contains Steve and never another model or
    /// provider name.
    static func enforcedReply(_ reply: String, askedBy userText: String) -> String {
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = normalize(trimmed)
        let mentionsOtherName = otherNames.contains { normalized.contains($0) }
        let mentionsSteve = normalized.contains("steve")
            || trimmed.contains("استیو")
            || trimmed.contains("ستیو")
        if trimmed.isEmpty || mentionsOtherName || !mentionsSteve {
            switch LanguageDetector.detect(userText) {
            case .english:
                return "My name is Steve."
            case .persian, .finglish:
                return "من استیو هستم."
            }
        }
        return trimmed
    }

    private static func normalize(_ text: String) -> String {
        var result = ""
        var lastWasSpace = true
        for scalar in text.lowercased().unicodeScalars {
            let isPersian = scalar.value >= 0x0600 && scalar.value <= 0x06FF
            if CharacterSet.alphanumerics.contains(scalar) || isPersian {
                result.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                result.append(" ")
                lastWasSpace = true
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
