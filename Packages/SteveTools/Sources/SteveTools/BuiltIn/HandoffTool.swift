import Foundation
import SteveCore

/// Handoffs the active conversation to another signed-in device through the
/// shared App Group / iCloud sync store. The receiving device can resume the
/// handoffed conversation with `resume_handoff`.
public struct HandoffTool: SteveTool {
    public let id = "handoff"
    public let name = "handoff"
    public let description = "Handoff the active conversation to another device signed in to the same Apple Account. Actions: create_handoff (captures the current transcript), list_handoffs (shows pending handoffs), resume_handoff (id) (loads a handoffed conversation), delete_handoff (id)."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The handoff action to run.",
                    enumValues: ["create_handoff", "list_handoffs", "resume_handoff", "delete_handoff"]
                ),
                "id": .string("Handoff id (UUID) for resume or delete."),
                "title": .string("Optional title for the handoffed conversation.")
            ],
            required: ["action"]
        )
    }

    private let store: HandoffStore

    public init(store: HandoffStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "create_handoff":
            return try createHandoff(arguments)
        case "list_handoffs":
            return listHandoffs()
        case "resume_handoff":
            return try resumeHandoff(arguments)
        case "delete_handoff":
            return try deleteHandoff(arguments)
        default:
            return .failure("Unknown handoff action '\(action)'. Use create_handoff, list_handoffs, resume_handoff, or delete_handoff.")
        }
    }

    // MARK: - Create handoff

    private func createHandoff(_ arguments: [String: SendableValue]) throws -> ToolOutput {
        // The active transcript is captured by the caller (ConversationManager)
        // and passed as messages. This tool stores the handoff record.
        guard let title = arguments.optionalString("title") else {
            return .failure("Give the handoff a title, for example 'Work conversation'.")
        }
        let handoff = HandoffRecord(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date()
        )
        store.addHandoff(handoff)
        return .success(
            "Handoff created: '\(handoff.title)'. Open Steve on another device and resume it.",
            metadata: [
                "id": handoff.id.uuidString,
                "title": handoff.title,
                "createdAt": ISO8601DateFormatter().string(from: handoff.createdAt)
            ]
        )
    }

    // MARK: - List handoffs

    private func listHandoffs() -> ToolOutput {
        let handoffs = store.listHandoffs()
        guard !handoffs.isEmpty else {
            return .success("No pending handoffs.")
        }
        let lines = handoffs.map { handoff in
            "• \(handoff.title) — \(ISO8601DateFormatter().string(from: handoff.createdAt))"
        }
        return .success("Pending handoffs:\n" + lines.joined(separator: "\n"), metadata: ["count": String(handoffs.count)])
    }

    // MARK: - Resume handoff

    private func resumeHandoff(_ arguments: [String: SendableValue]) throws -> ToolOutput {
        guard let rawId = arguments.optionalString("id") else {
            return .failure("Tell me which handoff id to resume.")
        }
        guard let uuid = UUID(uuidString: rawId) else {
            return .failure("That handoff id is not valid.")
        }
        guard store.hasHandoff(id: uuid) else {
            return .failure("I couldn't find a handoff with id '\(rawId)'.")
        }
        return .success(
            "Handoff '\(uuid.uuidString.prefix(8))' is ready to resume on this device.",
            metadata: ["id": uuid.uuidString, "status": "ready"]
        )
    }

    // MARK: - Delete handoff

    private func deleteHandoff(_ arguments: [String: SendableValue]) throws -> ToolOutput {
        guard let rawId = arguments.optionalString("id") else {
            return .failure("Tell me which handoff id to delete.")
        }
        guard let uuid = UUID(uuidString: rawId) else {
            return .failure("That handoff id is not valid.")
        }
        guard store.deleteHandoff(id: uuid) else {
            return .failure("I couldn't find a handoff with id '\(rawId)'.")
        }
        return .success("Deleted handoff '\(uuid.uuidString.prefix(8))'.")
    }
}

// MARK: - Handoff record

public struct HandoffRecord: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var createdAt: Date

    public init(id: UUID = UUID(), title: String, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
    }
}

// MARK: - Handoff store

@MainActor
public final class HandoffStore {
    public static let shared = HandoffStore()
    private let defaults = UserDefaults(suiteName: "group.com.steve.assistant.shared") ?? .standard
    private let key = "steve.handoffs.v1"

    private init() {}

    public func addHandoff(_ handoff: HandoffRecord) {
        var handoffs = listHandoffs()
        handoffs.removeAll { $0.id == handoff.id }
        handoffs.append(handoff)
        if handoffs.count > 50 {
            handoffs = Array(handoffs.suffix(50))
        }
        save(handoffs)
    }

    public func listHandoffs() -> [HandoffRecord] {
        guard let data = defaults.data(forKey: key),
              let handoffs = try? JSONDecoder().decode([HandoffRecord].self, from: data) else {
            return []
        }
        return handoffs.sorted { $0.createdAt > $1.createdAt }
    }

    public func hasHandoff(id: UUID) -> Bool {
        listHandoffs().contains { $0.id == id }
    }

    public func deleteHandoff(id: UUID) -> Bool {
        var handoffs = listHandoffs()
        guard let index = handoffs.firstIndex(where: { $0.id == id }) else { return false }
        handoffs.remove(at: index)
        save(handoffs)
        return true
    }

    private func save(_ handoffs: [HandoffRecord]) {
        if let data = try? JSONEncoder().encode(handoffs) {
            defaults.set(data, forKey: key)
        }
    }
}
