import Foundation
import SteveCore

public enum ToolCallParserError: Error, LocalizedError, Sendable, Equatable {
    case invalidJSON
    case missingName

    public var errorDescription: String? {
        switch self {
        case .invalidJSON: return "The tool call is not valid JSON."
        case .missingName: return "The tool call has no tool name."
        }
    }
}

/// Parses tool calls from model text using `<tool_call>{...}</tool_call>` blocks and
/// generates the instructions that teach text-only providers the protocol.
public enum ToolCallParser {
    public static let openTag = "<tool_call>"
    public static let closeTag = "</tool_call>"

    /// Instructions appended to the system prompt when tools are available.
    public static func toolInstructions(for tools: [ToolDescriptor]) -> String {
        guard !tools.isEmpty else { return "" }
        var lines: [String] = []
        lines.append(
            "You can call tools. When a tool is needed, reply with only a <tool_call> block containing JSON like " +
            "{\"name\": \"tool_name\", \"arguments\": { ... }} and nothing else in that message. " +
            "Do not wrap it in markdown. After you receive the tool result, answer the user naturally."
        )
        lines.append("Available tools:")
        for tool in tools {
            lines.append("- \(tool.name): \(tool.description) Parameters JSON Schema: \(tool.parameters.jsonString)")
        }
        if tools.contains(where: { $0.name == "open_app" }) {
            lines.append(
                "Example: when the user says \"Open Safari\", reply only with " +
                "<tool_call>{\"name\": \"open_app\", \"arguments\": {\"app\": \"Safari\"}}</tool_call>"
            )
        }
        return lines.joined(separator: "\n")
    }

    /// Extracts the first balanced JSON object from raw text, honoring quoted strings.
    public static func extractJSONObject(from raw: String) -> String? {
        let characters = Array(raw)
        var startIndex: Int?
        var depth = 0
        var inString = false
        var escaped = false

        for index in characters.indices {
            let character = characters[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                continue
            }
            if character == "\"" {
                inString = true
                continue
            }
            if character == "{" {
                if depth == 0 {
                    startIndex = index
                }
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0, let start = startIndex {
                    return String(characters[start...index])
                }
            }
        }
        return nil
    }

    /// Parses a tool call from JSON. Accepts `{name, arguments}`, `{tool, parameters}`,
    /// and OpenAI's `{function: {name, arguments}}` shapes.
    public static func parseCall(from jsonString: String) throws -> ToolCall {
        guard let value = SendableValue.parse(json: jsonString), case .object(let object) = value else {
            throw ToolCallParserError.invalidJSON
        }

        var name: String?
        var rawArguments: SendableValue?

        if let function = object["function"]?.objectValue {
            name = function["name"]?.stringValue
            rawArguments = function["arguments"]
        }
        if name == nil {
            name = object["name"]?.stringValue ?? object["tool"]?.stringValue ?? object["tool_name"]?.stringValue
        }
        if rawArguments == nil {
            rawArguments = object["arguments"] ?? object["parameters"] ?? object["args"] ?? object["input"]
        }
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolCallParserError.missingName
        }

        let argumentsJSON: String
        switch rawArguments {
        case .object?:
            argumentsJSON = rawArguments?.jsonString() ?? "{}"
        case .string(let text)?:
            argumentsJSON = extractJSONObject(from: text) ?? "{}"
        default:
            argumentsJSON = "{}"
        }
        let callID = "call_" + UUID().uuidString.prefix(8)
        return ToolCall(id: callID, name: name, argumentsJSON: argumentsJSON)
    }

    /// Extracts complete tool calls from a full text response, returning the remaining visible text.
    public static func extractToolCalls(from text: String) -> (visibleText: String, calls: [ToolCall]) {
        var remaining = text[...]
        var visible = ""
        var calls: [ToolCall] = []

        while let openRange = remaining.range(of: openTag) {
            visible += remaining[..<openRange.lowerBound]
            let afterOpen = remaining[openRange.upperBound...]
            if let closeRange = afterOpen.range(of: closeTag) {
                let body = String(afterOpen[..<closeRange.lowerBound])
                if let json = extractJSONObject(from: body), let call = try? parseCall(from: json) {
                    calls.append(call)
                }
                remaining = afterOpen[closeRange.upperBound...]
            } else {
                remaining = ""
            }
        }
        visible += remaining
        return (visible.trimmingCharacters(in: .whitespacesAndNewlines), calls)
    }
}

/// Removes `<tool_call>` blocks from a token stream while preserving normal text,
/// even when a block spans multiple token deltas.
public struct StreamingToolCallFilter: Sendable {
    private var buffer = ""
    private var insideTag = false
    private var visibleText = ""
    public private(set) var calls: [ToolCall] = []

    public init() {}

    /// Feeds a token delta and returns the text that is safe to show.
    public mutating func feed(_ delta: String) -> String {
        buffer += delta
        var output = ""

        while true {
            if insideTag {
                if let closeRange = buffer.range(of: ToolCallParser.closeTag) {
                    let body = String(buffer[..<closeRange.lowerBound])
                    if let json = ToolCallParser.extractJSONObject(from: body),
                       let call = try? ToolCallParser.parseCall(from: json) {
                        calls.append(call)
                    }
                    buffer = String(buffer[closeRange.upperBound...])
                    insideTag = false
                    continue
                }
                break
            } else {
                if let openRange = buffer.range(of: ToolCallParser.openTag) {
                    output += buffer[..<openRange.lowerBound]
                    buffer = String(buffer[openRange.upperBound...])
                    insideTag = true
                    continue
                }
                let held = Self.partialTagPrefixLength(in: buffer, tag: ToolCallParser.openTag)
                let safeCount = buffer.count - held
                if safeCount > 0 {
                    output += buffer.prefix(safeCount)
                    buffer = String(buffer.dropFirst(safeCount))
                }
                break
            }
        }

        visibleText += output
        return output
    }

    /// Flushes leftovers at the end of the stream.
    public mutating func flush() -> (visible: String, calls: [ToolCall]) {
        let leftover = insideTag ? "" : buffer
        buffer = ""
        insideTag = false
        visibleText += leftover
        return (leftover, calls)
    }

    public var accumulatedVisibleText: String { visibleText }

    private static func partialTagPrefixLength(in text: String, tag: String) -> Int {
        let maxLength = min(text.count, tag.count - 1)
        guard maxLength > 0 else { return 0 }
        let suffix = String(text.suffix(maxLength))
        for length in stride(from: maxLength, through: 1, by: -1) {
            if tag.hasPrefix(String(suffix.suffix(length))) {
                return length
            }
        }
        return 0
    }
}
