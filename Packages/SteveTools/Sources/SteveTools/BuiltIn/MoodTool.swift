import Foundation
import SteveCore

/// Gets or sets Steve's current mood, which shapes avatar expressions and reply tone.
public struct MoodTool: SteveTool {
    public let id = "mood"
    public let name = "mood"
    public let description = "Get or set Steve's current mood. Actions: get_mood (returns current mood), set_mood (sets mood to neutral, happy, excited, thoughtful, concerned, playful, or tired). Mood affects how Steve's avatar looks and how he replies."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The mood action to run.",
                    enumValues: ["get_mood", "set_mood"]
                ),
                "mood": .string("The mood to set: neutral, happy, excited, thoughtful, concerned, playful, or tired.")
            ],
            required: ["action"]
        )
    }

    private let store: MoodStore

    public init(store: MoodStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "get_mood":
            return getMood()
        case "set_mood":
            return setMood(arguments)
        default:
            return .failure("Unknown mood action '\(action)'. Use get_mood or set_mood.")
        }
    }

    private func getMood() -> ToolOutput {
        let mood = store.currentMood
        return .success(
            "Steve is feeling \(mood.title.lowercased()).",
            metadata: ["mood": mood.rawValue]
        )
    }

    private func setMood(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawMood = arguments.optionalString("mood"),
              let mood = Mood(rawValue: rawMood) else {
            let validMoods = Mood.allCases.map { $0.rawValue }.joined(separator: ", ")
            return .failure("set_mood needs a valid mood: \(validMoods).")
        }
        store.setMood(mood)
        return .success(
            "Steve is now feeling \(mood.title.lowercased()).",
            metadata: ["mood": mood.rawValue]
        )
    }
}
