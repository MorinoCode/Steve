import Foundation

/// The plugin contract implemented by every Steve tool.
public protocol SteveTool: Sendable {
    var id: String { get }
    var name: String { get }
    var description: String { get }
    var parametersSchema: ToolJSONSchema { get }
    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput
}

/// Alias kept for documentation parity with the architecture notes.
public typealias ToolProtocol = SteveTool

public extension SteveTool {
    /// The descriptor sent to LLM providers.
    var descriptor: ToolDescriptor {
        ToolDescriptor(id: id, name: name, description: description, parameters: parametersSchema)
    }
}

/// Errors a tool can throw. The registry maps them to user-friendly messages.
public enum ToolExecutionError: Error, LocalizedError, Sendable, Equatable {
    case missingArgument(String)
    case invalidArgument(String)
    case permissionDenied(String)
    case notAvailable(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingArgument(let name):
            return "The tool needs a value for '\(name)'."
        case .invalidArgument(let message):
            return message
        case .permissionDenied(let message):
            return "Permission is needed: \(message)"
        case .notAvailable(let message):
            return message
        case .executionFailed(let message):
            return message
        }
    }
}

public extension Dictionary where Key == String, Value == SendableValue {
    func requiredString(_ key: String) throws -> String {
        guard let value = self[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            throw ToolExecutionError.missingArgument(key)
        }
        return value
    }

    func optionalString(_ key: String) -> String? {
        guard let value = self[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    func optionalDouble(_ key: String) -> Double? {
        self[key]?.doubleValue
    }

    func optionalInt(_ key: String) -> Int? {
        self[key]?.intValue
    }

    func optionalBool(_ key: String) -> Bool? {
        self[key]?.boolValue
    }
}
