import Foundation
import AVFoundation

/// Quality tier of an installed Apple Persian voice.
///
/// Apple exposes no public "naturalness" API, so this mirrors the identifier
/// and quality conventions already used by `VoiceSynthesizer`:
/// Siri Natural > Premium > Enhanced > compact.
public enum PersianVoiceQuality: Int, Codable, CaseIterable, Comparable, Sendable {
    case unknown = 0
    case compact = 1
    case enhanced = 2
    case premium = 3
    case siriNatural = 4

    public static func < (lhs: PersianVoiceQuality, rhs: PersianVoiceQuality) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var title: String {
        switch self {
        case .unknown: return "Unavailable"
        case .compact: return "Compact"
        case .enhanced: return "Enhanced"
        case .premium: return "Premium"
        case .siriNatural: return "Siri Natural"
        }
    }

    /// True for voices that sound natural enough to prefer without a warning.
    public var isNatural: Bool {
        self >= .premium
    }
}

/// A lightweight, testable description of one Persian voice.
public struct PersianVoiceCandidate: Hashable, Sendable, Identifiable {
    public let identifier: String
    public let name: String
    public let language: String
    public let quality: PersianVoiceQuality
    public let isHumanLike: Bool

    public var id: String { identifier }

    public init(
        identifier: String,
        name: String,
        language: String,
        quality: PersianVoiceQuality,
        isHumanLike: Bool = true
    ) {
        self.identifier = identifier
        self.name = name
        self.language = language
        self.quality = quality
        self.isHumanLike = isHumanLike
    }

    public var displayName: String {
        "\(name) · \(quality.title) (\(language))"
    }
}

/// Read-only status of Persian speech synthesis on this device.
public struct PersianVoiceStatus: Equatable, Sendable {
    /// Installed Persian voices, best first.
    public let candidates: [PersianVoiceCandidate]
    /// The voice Steve will use for Persian replies, when one exists.
    public let selected: PersianVoiceCandidate?
    /// True when the device has a premium, Siri Natural, or enhanced Persian voice.
    public let hasHighQualityVoice: Bool

    public init(
        candidates: [PersianVoiceCandidate],
        selected: PersianVoiceCandidate? = nil,
        hasHighQualityVoice: Bool? = nil
    ) {
        self.candidates = candidates
        self.selected = selected ?? candidates.first
        self.hasHighQualityVoice = hasHighQualityVoice ?? (self.selected?.quality.isNatural ?? false)
    }

    public var hasPersianVoice: Bool { selected != nil }
    public var needsInstall: Bool { selected == nil }
    public var isNatural: Bool { selected?.quality.isNatural ?? false }
    public var naturalVoiceInstalled: Bool { candidates.contains { $0.quality.isNatural } }

    /// One-line status suitable for Settings.
    public var summary: String {
        guard let selected else {
            return "No Persian system voice is installed. Steve will fall back to another voice until one is installed."
        }
        if selected.quality.isNatural {
            return "Persian voice ready: \(selected.displayName)."
        }
        return "Persian voice ready: \(selected.displayName). For a more natural sound, download a Premium or Enhanced Persian voice."
    }

    /// Where to enable or install a Persian voice on this platform.
    public var settingsPath: String {
        #if os(macOS)
        return "System Settings → Accessibility → Spoken Content → System Voice → Manage Voices…"
        #else
        return "Settings → Accessibility → Spoken Content → Voices → Persian"
        #endif
    }

    /// Localized install steps shown by the app when no natural Persian voice is present.
    public var installSteps: [String] {
        [
            "Open \(settingsPath).",
            "Find Persian (Iran) in the voice list.",
            "Download a Premium or Enhanced voice. Siri Natural is best when available.",
            "Return to Steve. Persian replies will use the best installed Persian voice automatically.",
        ]
    }

    /// Full plain-text guidance for Settings and direct questions.
    public var guidance: String {
        var lines = [summary, ""]
        lines.append("Install a more natural Persian voice:")
        for (index, step) in installSteps.enumerated() {
            lines.append("\(index + 1). \(step)")
        }
        return lines.joined(separator: "\n")
    }
}

/// Finds and ranks Apple Persian voices. FluidAudio 0.18.7's bundled neural
/// voices (Kokoro, Chatterbox Multilingual, Supertonic-3, PocketTTS) do not
/// include Persian, so the strongest on-device Persian path is the best
/// installed Apple `fa-IR` voice, with clear install guidance when none exists.
public enum PersianVoiceSupport {
    /// BCP-47 language used for Persian replies.
    public static let language = "fa-IR"

    /// Threshold used when classifying a voice's quality tier from Apple's raw values.
    public static let enhancedRawQuality = 2
    public static let premiumRawQuality = 3

    /// True for `fa`, `fa-IR`, `fa_IR`, and similar Persian language tags.
    public static func isPersianLanguage(_ identifier: String) -> Bool {
        let lower = identifier.lowercased().replacingOccurrences(of: "_", with: "-")
        return lower == "fa" || lower.hasPrefix("fa-")
    }

    /// Matches `VoiceSynthesizer`'s filter for voices suitable for an assistant.
    public static func isHumanLikeVoice(identifier: String) -> Bool {
        let lower = identifier.lowercased()
        return !lower.contains("eloquence") && !lower.contains("speech.synthesis.voice.")
    }

    /// Classifies an Apple voice by its identifier and raw `AVSpeechSynthesisVoiceQuality`.
    public static func quality(identifier: String, rawQuality: Int) -> PersianVoiceQuality {
        guard isHumanLikeVoice(identifier: identifier) else { return .unknown }
        if identifier.lowercased().contains(".siri.natural.") {
            return .siriNatural
        }
        if rawQuality >= premiumRawQuality {
            return .premium
        }
        if rawQuality >= enhancedRawQuality {
            return .enhanced
        }
        return .compact
    }

    /// Orders Persian voices from most natural to least natural and removes
    /// duplicate names for the same language, keeping the higher-quality copy.
    public static func rankedCandidates(
        from candidates: [PersianVoiceCandidate],
        language requestedLanguage: String = PersianVoiceSupport.language
    ) -> [PersianVoiceCandidate] {
        let requested = requestedLanguage.lowercased().replacingOccurrences(of: "_", with: "-")
        let filtered = candidates.filter { candidate in
            candidate.isHumanLike
                && candidate.quality != .unknown
                && isPersianLanguage(candidate.language)
        }
        let sorted = filtered.sorted { lhs, rhs in
            if lhs.quality != rhs.quality { return lhs.quality > rhs.quality }
            let lhsExact = normalizedLanguage(lhs.language) == requested
            let rhsExact = normalizedLanguage(rhs.language) == requested
            if lhsExact != rhsExact { return lhsExact }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.identifier < rhs.identifier
        }
        var seen = Set<String>()
        var unique: [PersianVoiceCandidate] = []
        for candidate in sorted {
            let key = "\(normalizedLanguage(candidate.language))|\(candidate.name.lowercased())"
            if seen.insert(key).inserted {
                unique.append(candidate)
            }
        }
        return unique
    }

    /// Converts an `AVSpeechSynthesisVoice` into a testable candidate.
    public static func candidate(for voice: AVSpeechSynthesisVoice) -> PersianVoiceCandidate {
        PersianVoiceCandidate(
            identifier: voice.identifier,
            name: voice.name,
            language: voice.language,
            quality: quality(identifier: voice.identifier, rawQuality: voice.quality.rawValue),
            isHumanLike: isHumanLikeVoice(identifier: voice.identifier)
        )
    }

    /// All installed, human-like Persian voices, best first.
    public static func availableVoices(language: String = PersianVoiceSupport.language) -> [AVSpeechSynthesisVoice] {
        let systemVoices = AVSpeechSynthesisVoice.speechVoices()
        let candidates = systemVoices.map(candidate(for:))
        let ranked = rankedCandidates(from: candidates, language: language)
        let byID = Dictionary(uniqueKeysWithValues: systemVoices.map { ($0.identifier, $0) })
        return ranked.compactMap { byID[$0.identifier] }
    }

    /// The strongest installed Persian voice for the requested language.
    ///
    /// Prefers Siri Natural, then Premium, Enhanced, and compact voices. Returns
    /// `nil` when no approved Persian voice is installed so callers can show
    /// install guidance instead of silently picking a poor voice.
    public static func bestVoice(
        from voices: [AVSpeechSynthesisVoice]? = nil,
        language: String = PersianVoiceSupport.language
    ) -> AVSpeechSynthesisVoice? {
        let systemVoices = voices ?? AVSpeechSynthesisVoice.speechVoices()
        let ranked = rankedCandidates(from: systemVoices.map(candidate(for:)), language: language)
        guard let best = ranked.first else { return nil }
        return systemVoices.first { $0.identifier == best.identifier }
    }

    /// Current status based on installed system voices.
    public static func status(language: String = PersianVoiceSupport.language) -> PersianVoiceStatus {
        let systemVoices = AVSpeechSynthesisVoice.speechVoices()
        let candidates = rankedCandidates(from: systemVoices.map(candidate(for:)), language: language)
        return PersianVoiceStatus(
            candidates: candidates,
            selected: candidates.first,
            hasHighQualityVoice: candidates.contains { $0.quality >= .enhanced }
        )
    }

    /// Builds status from pre-ranked candidates (useful for previews and tests).
    public static func status(for candidates: [PersianVoiceCandidate]) -> PersianVoiceStatus {
        PersianVoiceStatus(
            candidates: candidates,
            selected: candidates.first,
            hasHighQualityVoice: candidates.contains { $0.quality >= .enhanced }
        )
    }

    private static func normalizedLanguage(_ language: String) -> String {
        language.lowercased().replacingOccurrences(of: "_", with: "-")
    }
}
