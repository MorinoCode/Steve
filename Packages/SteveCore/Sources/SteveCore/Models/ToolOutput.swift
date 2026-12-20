import Foundation

/// The value returned by a tool execution.
public struct ToolOutput: Codable, Hashable, Sendable {
    public var content: String
    public var metadata: [String: String]
    public var isError: Bool

    public init(content: String, metadata: [String: String] = [:], isError: Bool = false) {
        self.content = content
        self.metadata = metadata
        self.isError = isError
    }

    public static func success(_ content: String, metadata: [String: String] = [:]) -> ToolOutput {
        ToolOutput(content: content, metadata: metadata, isError: false)
    }

    public static func failure(_ message: String, metadata: [String: String] = [:]) -> ToolOutput {
        ToolOutput(content: message, metadata: metadata, isError: true)
    }
}

/// A recorded execution of a tool: which tool ran, with what input, and what it returned.
public struct ToolResult: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let toolID: String
    public let toolName: String
    public let argumentsJSON: String
    public let output: ToolOutput
    public let duration: TimeInterval
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        toolID: String,
        toolName: String,
        argumentsJSON: String = "{}",
        output: ToolOutput,
        duration: TimeInterval = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.toolID = toolID
        self.toolName = toolName
        self.argumentsJSON = argumentsJSON
        self.output = output
        self.duration = duration
        self.createdAt = createdAt
    }
}
