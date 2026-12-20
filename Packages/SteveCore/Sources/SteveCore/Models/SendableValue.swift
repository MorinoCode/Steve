import Foundation
import CoreFoundation

/// A JSON-compatible, `Sendable` value type used for tool arguments and tool results.
public enum SendableValue: Hashable, Sendable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([SendableValue])
    case object([String: SendableValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
            return
        }
        if let boolValue = try? container.decode(Bool.self) {
            self = .bool(boolValue)
            return
        }
        if let numberValue = try? container.decode(Double.self) {
            self = .number(numberValue)
            return
        }
        if let stringValue = try? container.decode(String.self) {
            self = .string(stringValue)
            return
        }
        if let arrayValue = try? container.decode([SendableValue].self) {
            self = .array(arrayValue)
            return
        }
        if let objectValue = try? container.decode([String: SendableValue].self) {
            self = .object(objectValue)
            return
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value.")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .number(let value):
            if value.isFinite, value.rounded() == value, abs(value) < 9_000_000_000_000_000 {
                try container.encode(Int(value))
            } else {
                try container.encode(value)
            }
        case .bool(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        case .array(let values):
            try container.encode(values)
        case .object(let values):
            try container.encode(values)
        }
    }

    // MARK: - Accessors

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let value): return value
        case .string(let value): return Double(value)
        case .bool(let value): return value ? 1 : 0
        default: return nil
        }
    }

    public var intValue: Int? {
        doubleValue.map { Int($0) }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let value):
            return value
        case .number(let value):
            return value != 0
        case .string(let value):
            switch value.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        default:
            return nil
        }
    }

    public var arrayValue: [SendableValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: SendableValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// Compact human-readable form used inside prompts.
    public var stringified: String {
        switch self {
        case .string(let value): return value
        case .number(let value):
            if value.rounded() == value, abs(value) < 9_000_000_000_000_000 {
                return String(Int(value))
            }
            return String(value)
        case .bool(let value): return value ? "true" : "false"
        case .null: return "null"
        case .array(let values): return "[" + values.map(\.stringified).joined(separator: ", ") + "]"
        case .object(let values):
            let pairs = values.keys.sorted().map { "\($0): \(values[$0]?.stringified ?? "null")" }
            return "{" + pairs.joined(separator: ", ") + "}"
        }
    }

    /// Encodes the value as deterministic JSON text.
    public func jsonString(pretty: Bool = false) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Parses JSON text into a `SendableValue`.
    public static func parse(json: String) -> SendableValue? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(SendableValue.self, from: data)
    }

    /// Best-effort bridge from `JSONSerialization` output.
    public static func from(any value: Any) -> SendableValue {
        if value is NSNull { return .null }
        if let string = value as? String { return .string(string) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.doubleValue)
        }
        if let array = value as? [Any] {
            return .array(array.map { SendableValue.from(any: $0) })
        }
        if let dictionary = value as? [String: Any] {
            return .object(dictionary.mapValues { SendableValue.from(any: $0) })
        }
        return .string(String(describing: value))
    }
}
