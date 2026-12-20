import Foundation

public enum ChatRole: String, Codable, Hashable, Sendable {
    case system
    case user
    case assistant
    case tool
}

/// A tool invocation requested by the model.
public struct ToolCall: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var argumentsJSON: String

    public init(id: String = UUID().uuidString, name: String, argumentsJSON: String = "{}") {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }

    public init(id: String = UUID().uuidString, name: String, arguments: [String: SendableValue]) {
        self.id = id
        self.name = name
        self.argumentsJSON = SendableValue.object(arguments).jsonString() ?? "{}"
    }

    /// Parsed arguments. Returns an empty dictionary when the JSON is not an object.
    public var arguments: [String: SendableValue] {
        guard let parsed = SendableValue.parse(json: argumentsJSON),
              case .object(let dictionary) = parsed else {
            return [:]
        }
        return dictionary
    }
}

/// One turn in a conversation.
public struct ChatMessage: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var role: ChatRole
    public var content: String
    public var toolCalls: [ToolCall]
    public var toolCallID: String?
    public var toolName: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        role: ChatRole,
        content: String,
        toolCalls: [ToolCall] = [],
        toolCallID: String? = nil,
        toolName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.createdAt = createdAt
    }

    public static func system(_ content: String) -> ChatMessage {
        ChatMessage(role: .system, content: content)
    }

    public static func user(_ content: String) -> ChatMessage {
        ChatMessage(role: .user, content: content)
    }

    public static func assistant(_ content: String, toolCalls: [ToolCall] = []) -> ChatMessage {
        ChatMessage(role: .assistant, content: content, toolCalls: toolCalls)
    }

    public static func tool(_ content: String, callID: String, name: String) -> ChatMessage {
        ChatMessage(role: .tool, content: content, toolCallID: callID, toolName: name)
    }
}
