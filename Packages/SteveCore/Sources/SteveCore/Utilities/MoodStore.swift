import Foundation

/// Steve's current mood, which shapes avatar expressions and reply tone.
public enum Mood: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case neutral
    case happy
    case excited
    case thoughtful
    case concerned
    case playful
    case tired

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .neutral: return "Neutral"
        case .happy: return "Happy"
        case .excited: return "Excited"
        case .thoughtful: return "Thoughtful"
        case .concerned: return "Concerned"
        case .playful: return "Playful"
        case .tired: return "Tired"
        }
    }

    /// Avatar expression adjustments for this mood.
    public var browLift: CGFloat {
        switch self {
        case .happy, .excited, .playful: return 0.05
        case .concerned: return 0.08
        case .thoughtful: return 0.03
        case .tired: return -0.02
        case .neutral: return 0
        }
    }

    public var eyeSquint: CGFloat {
        switch self {
        case .happy: return 0.9
        case .excited: return 0.85
        case .playful: return 0.88
        case .tired: return 0.7
        case .concerned: return 0.95
        case .thoughtful: return 0.92
        case .neutral: return 1.0
        }
    }

    public var headRoll: CGFloat {
        switch self {
        case .playful: return 5
        case .happy: return 3
        case .excited: return 2
        case .concerned: return -3
        case .thoughtful: return -2
        case .tired: return -1
        case .neutral: return 0
        }
    }

    public var animationEnergyDelta: Double {
        switch self {
        case .excited: return 0.3
        case .playful: return 0.2
        case .happy: return 0.15
        case .neutral: return 0
        case .thoughtful: return -0.1
        case .concerned: return -0.15
        case .tired: return -0.3
        }
    }
}

/// Detects mood from user message text using simple keyword matching.
public enum MoodDetector {
    private static let happyKeywords = [
        "great", "awesome", "love", "happy", "excited", "wonderful", "fantastic",
        "amazing", "good", "nice", "thank", "thanks", "yay", "woohoo",
        "خوب", "عالیه", "دوست دارم", "خوشحالم", "ممنون", "مرسی", "عالیه", "بسیار خوب"
    ]
    private static let concernedKeywords = [
        "worried", "sad", "bad", "terrible", "awful", "hate", "angry", "frustrated",
        "upset", "disappointed", "scared", "afraid", "stress", "problem", "issue",
        "ناراحت", "بد", "عصبانی", "морд", "م problema", "نپسند", "م�ور", "استرس"
    ]
    private static let tiredKeywords = [
        "tired", "exhausted", "sleepy", "fatigue", "worn out", "drained",
        "كلفي", "עייף", "خسته", "עייפה", "ملConsidering", "سucks"
    ]
    private static let playfulKeywords = [
        "joke", "funny", "lol", "haha", "hehe", "pun", "riddle", "game", "play",
        "ذوق", "طنز", "خنده", "بازی", "fun", "entertain", "amuse"
    ]
    private static let thoughtfulKeywords = [
        "think", "thinking", "wonder", "curious", "question", "why", "how",
        "consider", "reflect", "ponder", "meaning", "philosophy",
        "فکر", "سوال", "چرا", "چطور", "معنی", "تامل"
    }

    /// Detects mood from text. Returns neutral when no strong signal.
    public static func detect(_ text: String) -> Mood {
        let lower = text.lowercased()
        let tokens = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)

        var scores: [Mood: Int] = [:]

        for keyword in happyKeywords {
            if lower.contains(keyword) || tokens.contains(keyword) {
                scores[.happy, default: 0] += 1
            }
        }
        for keyword in concernedKeywords {
            if lower.contains(keyword) || tokens.contains(keyword) {
                scores[.concerned, default: 0] += 1
            }
        }
        for keyword in tiredKeywords {
            if lower.contains(keyword) || tokens.contains(keyword) {
                scores[.tired, default: 0] += 1
            }
        }
        for keyword in playfulKeywords {
            if lower.contains(keyword) || tokens.contains(keyword) {
                scores[.playful, default: 0] += 1
            }
        }
        for keyword in thoughtfulKeywords {
            if lower.contains(keyword) || tokens.contains(keyword) {
                scores[.thoughtful, default: 0] += 1
            }
        }

        // Excited needs strong signal (exclamation marks + happy words)
        if scores[.happy, default: 0] >= 2 && lower.contains("!") {
            scores[.excited, default: 0] += 2
        }

        guard let top = scores.max(by: { $0.value < $1.value }), top.value > 0 else {
            return .neutral
        }
        return top.key
    }
}

/// Local storage for Steve's current mood.
public final class MoodStore: @unchecked Sendable {
    public static let shared = MoodStore()

    private static let moodKey = "steve.mood.v1"

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var memoryMood: Mood = .neutral

    public init(suiteName: String? = nil, inMemory: Bool = false) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
    }

    /// Current mood.
    public var currentMood: Mood {
        lock.lock()
        defer { lock.unlock() }
        if let defaults, let data = defaults.data(forKey: moodKey),
           let mood = try? JSONDecoder().decode(Mood.self, from: data) {
            return mood
        }
        return memoryMood
    }

    /// Sets the current mood and persists it.
    public func setMood(_ mood: Mood) {
        lock.lock()
        memoryMood = mood
        if let defaults, let encoded = try? JSONEncoder().encode(mood) {
            defaults.set(encoded, forKey: moodKey)
        }
        lock.unlock()
        postChanged()
    }

    /// Resets mood to neutral.
    public func resetToNeutral() {
        setMood(.neutral)
    }

    // MARK: - Private

    private func postChanged() {
        NotificationCenter.default.post(name: .steveMoodChanged, object: nil)
    }
}

public extension Notification.Name {
    /// Posted when Steve's mood changes.
    static let steveMoodChanged = Notification.Name("com.steve.assistant.moodChanged")
}
