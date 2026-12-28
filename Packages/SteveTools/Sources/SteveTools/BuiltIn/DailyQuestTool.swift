import Foundation
import SteveCore

/// Steve's daily quest: a small suggested action that resets each day, with a
/// consecutive-day streak. Use get_quest to see today's quest, complete_quest
/// when the user finishes it, and reset_streak to clear the streak.
public struct DailyQuestTool: SteveTool {
    public let id = "daily_quest"
    public let name = "daily_quest"
    public let description = "Get, complete, or reset Steve's daily quest. Actions: get_quest (returns today's suggested action), complete_quest (marks today's quest done and advances the streak), reset_streak (clears the streak without completing)."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The daily quest action to run.",
                    enumValues: ["get_quest", "complete_quest", "reset_streak"]
                )
            ],
            required: ["action"]
        )
    }

    private let store: DailyQuestStore

    public init(store: DailyQuestStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "get_quest":
            return getQuest()
        case "complete_quest":
            return completeQuest()
        case "reset_streak":
            return resetStreak()
        default:
            return .failure("Unknown daily quest action '\(action)'. Use get_quest, complete_quest, or reset_streak.")
        }
    }

    private func getQuest() -> ToolOutput {
        let quest = store.currentQuest
        let status = quest.isCompleted ? " (completed today ✅)" : ""
        let streakText = quest.streak > 0 ? " — streak: \(quest.streak) day\(quest.streak == 1 ? "" : "s")" : ""
        return .success(
            "Today's quest: \(quest.text)\(status)\(streakText)",
            metadata: [
                "questText": quest.text,
                "isCompleted": quest.isCompleted ? "true" : "false",
                "streak": String(quest.streak),
                "date": ISO8601DateFormatter().string(from: quest.date)
            ]
        )
    }

    private func completeQuest() -> ToolOutput {
        guard let quest = store.completeQuest() else {
            return .failure("Could not complete the daily quest.")
        }
        return .success(
            "Quest completed! '\(quest.text)'. Streak: \(quest.streak) day\(quest.streak == 1 ? "" : "s").",
            metadata: [
                "questText": quest.text,
                "isCompleted": "true",
                "streak": String(quest.streak)
            ]
        )
    }

    private func resetStreak() -> ToolOutput {
        store.resetStreak()
        return .success("Daily quest streak reset.")
    }
}
