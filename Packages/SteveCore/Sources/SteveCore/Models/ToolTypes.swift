import Foundation

/// A JSON Schema description of a tool's parameters (draft-07 object schema subset).
public struct ToolJSONSchema: Codable, Hashable, Sendable {
    /// Description of an array element type.
    public struct Item: Codable, Hashable, Sendable {
        public var type: String
        public var description: String?
        public var enumValues: [String]?

        public init(type: String, description: String? = nil, enumValues: [String]? = nil) {
            self.type = type
            self.description = description
            self.enumValues = enumValues
        }

        private enum CodingKeys: String, CodingKey {
            case type
            case description
            case enumValues = "enum"
        }
    }

    public struct Property: Codable, Hashable, Sendable {
        public var type: String
        public var description: String?
        public var enumValues: [String]?
        public var items: Item?
        public var properties: [String: Property]?
        public var required: [String]?

        public init(
            type: String,
            description: String? = nil,
            enumValues: [String]? = nil,
            items: Item? = nil,
            properties: [String: Property]? = nil,
            required: [String]? = nil
        ) {
            self.type = type
            self.description = description
            self.enumValues = enumValues
            self.items = items
            self.properties = properties
            self.required = required
        }

        private enum CodingKeys: String, CodingKey {
            case type
            case description
            case enumValues = "enum"
            case items
            case properties
            case required
        }

        public static func string(_ description: String, enumValues: [String]? = nil) -> Property {
            Property(type: "string", description: description, enumValues: enumValues)
        }

        public static func number(_ description: String) -> Property {
            Property(type: "number", description: description)
        }

        public static func integer(_ description: String) -> Property {
            Property(type: "integer", description: description)
        }

        public static func boolean(_ description: String) -> Property {
            Property(type: "boolean", description: description)
        }

        public static func array(of items: Property, description: String) -> Property {
            Property(
                type: "array",
                description: description,
                items: Item(type: items.type, description: items.description, enumValues: items.enumValues)
            )
        }

        public static func object(
            properties: [String: Property],
            required: [String] = [],
            description: String? = nil
        ) -> Property {
            Property(type: "object", description: description, properties: properties, required: required)
        }
    }

    public var type: String
    public var properties: [String: Property]
    public var required: [String]
    public var additionalProperties: Bool

    public init(
        properties: [String: Property] = [:],
        required: [String] = [],
        additionalProperties: Bool = false
    ) {
        self.type = "object"
        self.properties = properties
        self.required = required
        self.additionalProperties = additionalProperties
    }

    public static func object(
        properties: [String: Property] = [:],
        required: [String] = []
    ) -> ToolJSONSchema {
        ToolJSONSchema(properties: properties, required: required)
    }

    public var jsonString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// A `SendableValue` representation, useful inside prompts.
    public var value: SendableValue {
        .object([
            "type": .string(type),
            "properties": .object(properties.mapValues { $0.value }),
            "required": .array(required.map { .string($0) }),
            "additionalProperties": .bool(additionalProperties),
        ])
    }

    /// A JSONSerialization-compatible object (for provider request bodies).
    public func jsonObject() -> [String: Any] {
        guard let data = jsonString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            return ["type": "object", "properties": [String: Any](), "required": [String]()]
        }
        return dictionary
    }
}

extension ToolJSONSchema.Item {
    var value: SendableValue {
        var result: [String: SendableValue] = ["type": .string(type)]
        if let description { result["description"] = .string(description) }
        if let enumValues { result["enum"] = .array(enumValues.map { .string($0) }) }
        return .object(result)
    }
}

extension ToolJSONSchema.Property {
    var value: SendableValue {
        var result: [String: SendableValue] = ["type": .string(type)]
        if let description { result["description"] = .string(description) }
        if let enumValues { result["enum"] = .array(enumValues.map { .string($0) }) }
        if let items { result["items"] = items.value }
        if let properties { result["properties"] = .object(properties.mapValues { $0.value }) }
        if let required { result["required"] = .array(required.map { .string($0) }) }
        return .object(result)
    }
}

/// A tool definition that can be sent to an LLM provider.
public struct ToolDescriptor: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var description: String
    public var parameters: ToolJSONSchema

    public init(id: String, name: String, description: String, parameters: ToolJSONSchema) {
        self.id = id
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}
