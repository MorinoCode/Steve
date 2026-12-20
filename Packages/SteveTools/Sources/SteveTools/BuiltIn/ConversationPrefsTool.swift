import Foundation
import SteveCore

/// Reads and changes how Steve talks: reply length and continuous conversation
/// (listening for follow-ups without the wake word until silence).
public struct ConversationPrefsTool: SteveTool {
    public let id = "conversation_prefs"
    public let name = "conversation_prefs"
    public let description = "Read or change how Steve talks. Actions: get_settings (returns current reply length and continuous conversation mode), set_reply_length (length: short, normal, or detailed), set_continuous_listening (enabled: true or false; keep listening for follow-ups after replies until silence). Use when the user says keep it short, be brief, explain more, give more detail, answer normally, keep listening after replies, turn continuous conversation on or off, or asks about these settings."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["get_settings", "set_reply_length", "set_continuous_listening"]
                ),
                "length": .string(
                    "Desired reply length for set_reply_length.",
                    enumValues: ReplyLength.allCases.map(\.rawValue)
                ),
                "enabled": .boolean("Whether continuous conversation should be on for set_continuous_listening."),
            ],
            required: ["action"]
        )
    }

    private let store: AssistantPreferencesStore

    public init(store: AssistantPreferencesStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "get_settings":
            let length = store.loadReplyLength()
            let continueConversation = store.loadContinueConversation()
            return .success(
                "Reply length: \(length.rawValue). Continuous conversation: \(continueConversation ? "on" : "off").",
                metadata: [
                    "replyLength": length.rawValue,
                    "length": length.rawValue,
                    "continueConversation": continueConversation ? "true" : "false",
                    "enabled": continueConversation ? "true" : "false",
                ]
            )
        case "set_reply_length":
            guard let raw = arguments.optionalString("length")?.lowercased() else {
                return .failure("Tell me the reply length: short, normal, or detailed.")
            }
            guard let length = ReplyLength(rawValue: raw) else {
                return .failure("Unknown reply length '\(raw)'. Use short, normal, or detailed.")
            }
            store.saveReplyLength(length)
            let confirmation: String
            switch length {
            case .short:
                confirmation = "Okay, I'll keep replies short from now on."
            case .normal:
                confirmation = "Okay, I'll answer normally again."
            case .detailed:
                confirmation = "Okay, I'll explain more and give you more detail from now on."
            }
            return .success(confirmation, metadata: [
                "replyLength": length.rawValue,
                "length": length.rawValue,
            ])
        case "set_continuous_listening":
            guard let enabled = arguments.optionalBool("enabled") else {
                return .failure("Tell me whether continuous conversation should be on or off.")
            }
            store.saveContinueConversation(enabled)
            let content = enabled
                ? "Continuous conversation is on. I'll keep listening after replies until you stay quiet."
                : "Continuous conversation is off. I'll wait for the wake word after replies."
            return .success(content, metadata: [
                "continueConversation": enabled ? "true" : "false",
                "enabled": enabled ? "true" : "false",
            ])
        default:
            return .failure("Unknown conversation preference action '\(action)'. Use get_settings, set_reply_length, or set_continuous_listening.")
        }
    }
}
