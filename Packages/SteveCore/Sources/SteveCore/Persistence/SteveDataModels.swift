import Foundation
import SwiftData

/// SwiftData entity that stores the active `AvatarConfig` as an encoded payload.
/// All stored properties have defaults so the schema is CloudKit-compatible.
@Model
public final class AvatarProfile {
    public var id: UUID = UUID()
    public var name: String = "Steve"
    public var configData: Data = Data()
    public var isActive: Bool = true
    public var updatedAt: Date = Date.distantPast

    public init() {}

    public init(config: AvatarConfig, isActive: Bool = true) {
        self.id = config.id
        self.name = config.name
        self.configData = (try? JSONEncoder().encode(config)) ?? Data()
        self.isActive = isActive
        self.updatedAt = config.updatedAt
    }

    public func loadConfig() -> AvatarConfig {
        (try? JSONDecoder().decode(AvatarConfig.self, from: configData)) ?? .default
    }

    public func store(_ config: AvatarConfig) {
        self.id = config.id
        self.name = config.name
        if let encoded = try? JSONEncoder().encode(config) {
            self.configData = encoded
        }
        self.updatedAt = config.updatedAt
    }
}

/// SwiftData entity for a saved conversation transcript.
@Model
public final class ConversationSession {
    public var id: UUID = UUID()
    public var title: String = "New Conversation"
    public var createdAt: Date = Date.distantPast
    public var updatedAt: Date = Date.distantPast
    public var messagesData: Data = Data()
    /// Auto-inferred topic tags for the conversation (for example "weather", "calendar", "coding").
    public var topics: [String] = []

    public init() {}

    public init(title: String, createdAt: Date = Date()) {
        self.id = UUID()
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.messagesData = Data()
        self.topics = []
    }

    public func loadMessages() -> [ChatMessage] {
        (try? JSONDecoder().decode([ChatMessage].self, from: messagesData)) ?? []
    }

    public func store(messages: [ChatMessage]) {
        if let encoded = try? JSONEncoder().encode(messages) {
            self.messagesData = encoded
        }
        self.updatedAt = Date()
    }
}

/// SwiftData entity for per-plugin enablement and settings.
@Model
public final class PluginConfig {
    public var pluginID: String = ""
    public var isEnabled: Bool = true
    public var settingsData: Data = Data()
    public var updatedAt: Date = Date.distantPast

    public init() {}

    public init(pluginID: String, isEnabled: Bool = true, settings: [String: String] = [:]) {
        self.pluginID = pluginID
        self.isEnabled = isEnabled
        self.settingsData = (try? JSONEncoder().encode(settings)) ?? Data()
        self.updatedAt = Date()
    }

    public func loadSettings() -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: settingsData)) ?? [:]
    }

    public func store(settings: [String: String]) {
        if let encoded = try? JSONEncoder().encode(settings) {
            self.settingsData = encoded
        }
        self.updatedAt = Date()
    }
}

/// Central place for the SwiftData schema and container creation.
public enum StevePersistence {
    public static let schema = Schema([
        AvatarProfile.self,
        ConversationSession.self,
        PluginConfig.self,
    ])

    /// Creates the SwiftData container.
    /// - Parameters:
    ///   - inMemory: Use an in-memory store (tests and previews).
    ///   - cloudKitDatabase: Pass `.automatic` once the iCloud capability and a
    ///     development team are configured in the Xcode project.
    public static func makeContainer(
        inMemory: Bool = false,
        cloudKitDatabase: ModelConfiguration.CloudKitDatabase = .none
    ) throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "Steve",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: cloudKitDatabase
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    public static func makeInMemoryContainer() throws -> ModelContainer {
        try makeContainer(inMemory: true)
    }
}
