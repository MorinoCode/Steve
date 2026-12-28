import Foundation

/// Tracks Steve's daily quest: a small suggested action that resets each day,
/// plus a consecutive-day streak.
public final class DailyQuestStore: @unchecked Sendable {
    public static let shared = DailyQuestStore()

    private static let questsKey = "steve.dailyQuest.v1"
    private static let streakKey = "steve.dailyQuestStreak.v1"
    private static let lastCompletedKey = "steve.dailyQuestLastCompleted.v1"

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var memoryQuestDate: Date?
    private var memoryQuestText: String?
    private var memoryStreak: Int = 0
    private var memoryLastCompleted: Date?

    private let quests: [String] = [
        "Ask me about the weather in your city.",
        "Set a timer for 5 minutes and see what happens when it rings.",
        "Save a memory: tell me something you'd like me to remember about you.",
        "Ask me to convert 10 kilometers to miles.",
        "Create a quick note about something you need to do today.",
        "Ask me to translate 'hello' to Persian.",
        "Set a reminder for tomorrow morning.",
        "Ask me a question and see how I answer.",
        "Create a routine with two steps and run it.",
        "Ask me what I can do and explore my tools."
    ]

    public init(suiteName: String? = nil, inMemory: Bool = false) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
    }

    // MARK: - Current quest

    /// Returns today's quest, generating one if none exists for today.
    public var currentQuest: DailyQuest? {
        lock.lock()
        defer { lock.unlock() }
        let today = Calendar.current.startOfDay(for: Date())
        if let storedDate = storedQuestDate, Calendar.current.isDate(storedDate, inSameDayAs: today),
           let text = storedQuestText {
            return DailyQuest(date: storedDate, text: text, isCompleted: storedQuestCompleted, streak: storedStreak)
        }
        let newText = quests.randomElement() ?? "Ask me anything you're curious about."
        let quest = DailyQuest(date: today, text: newText, isCompleted: false, streak: storedStreak)
        persistQuest(date: today, text: newText, completed: false)
        return quest
    }

    /// Marks today's quest as completed and advances the streak.
    @discardableResult
    public func completeQuest() -> DailyQuest? {
        lock.lock()
        defer { lock.unlock() }
        let today = Calendar.current.startOfDay(for: Date())
        guard var quest = currentQuest else { return nil }
        guard !quest.isCompleted else { return quest }

        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let newStreak: Int
        if let lastCompleted = storedLastCompleted, Calendar.current.isDate(lastCompleted, inSameDayAs: yesterday) {
            newStreak = storedStreak + 1
        } else {
            newStreak = 1
        }

        quest = DailyQuest(date: today, text: quest.text, isCompleted: true, streak: newStreak)
        persistQuest(date: today, text: quest.text, completed: true, streak: newStreak)
        persistLastCompleted(today)
        return quest
    }

    /// Resets the streak without completing today's quest.
    public func resetStreak() {
        lock.lock()
        defer { lock.unlock() }
        persistStreak(0)
    }

    // MARK: - Private

    private var storedQuestDate: Date? {
        if let defaults, let data = defaults.data(forKey: questsKey),
           let decoded = try? JSONDecoder().decode(DailyQuestStorage.self, from: data) {
            return decoded.date
        }
        return memoryQuestDate
    }

    private var storedQuestText: String? {
        if let defaults, let data = defaults.data(forKey: questsKey),
           let decoded = try? JSONDecoder().decode(DailyQuestStorage.self, from: data) {
            return decoded.text
        }
        return memoryQuestText
    }

    private var storedQuestCompleted: Bool {
        if let defaults, let data = defaults.data(forKey: questsKey),
           let decoded = try? JSONDecoder().decode(DailyQuestStorage.self, from: data) {
            return decoded.completed
        }
        return false
    }

    private var storedStreak: Int {
        if let defaults, let data = defaults.data(forKey: streakKey),
           let value = try? JSONDecoder().decode(Int.self, from: data) {
            return value
        }
        return memoryStreak
    }

    private var storedLastCompleted: Date? {
        if let defaults, let data = defaults.data(forKey: lastCompletedKey),
           let date = try? JSONDecoder().decode(Date.self, from: data) {
            return date
        }
        return memoryLastCompleted
    }

    private func persistQuest(date: Date, text: String, completed: Bool, streak: Int? = nil) {
        let storage = DailyQuestStorage(date: date, text: text, completed: completed)
        if let defaults, let encoded = try? JSONEncoder().encode(storage) {
            defaults.set(encoded, forKey: questsKey)
        } else {
            memoryQuestDate = date
            memoryQuestText = text
        }
        if let streak {
            persistStreak(streak)
        }
    }

    private func persistStreak(_ value: Int) {
        if let defaults, let encoded = try? JSONEncoder().encode(value) {
            defaults.set(encoded, forKey: streakKey)
        } else {
            memoryStreak = value
        }
    }

    private func persistLastCompleted(_ date: Date) {
        if let defaults, let encoded = try? JSONEncoder().encode(date) {
            defaults.set(encoded, forKey: lastCompletedKey)
        } else {
            memoryLastCompleted = date
        }
    }
}

/// One daily quest with its completion state and current streak.
public struct DailyQuest: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public let text: String
    public var isCompleted: Bool
    public var streak: Int

    public init(date: Date, text: String, isCompleted: Bool, streak: Int) {
        self.id = UUID()
        self.date = date
        self.text = text
        self.isCompleted = isCompleted
        self.streak = streak
    }

    public var isToday: Bool {
        Calendar.current.isDate(date, inSameDayAs: Date())
    }
}

/// Persisted storage for today's quest.
private struct DailyQuestStorage: Codable {
    var date: Date
    var text: String
    var completed: Bool
}
