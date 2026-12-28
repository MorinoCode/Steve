import Foundation
import SteveCore
import SwiftData

/// Exports a conversation transcript to Markdown or JSON, saved locally in the
/// app's documents directory. Privacy-first: nothing leaves the device.
public struct ExportConversationTool: SteveTool {
    public let id = "export_conversation"
    public let name = "export_conversation"
    public let description = "Exports a conversation transcript to Markdown or JSON. Provide format ('markdown' or 'json') and optionally a conversation id. When no id is given, the active conversation is exported. The file is written to the app's documents directory and its path is returned."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "format": .string(
                    "Export format: 'markdown' or 'json'.",
                    enumValues: ["markdown", "json"]
                ),
                "conversationId": .string("Optional UUID of the conversation to export. When omitted, the active conversation is exported.")
            ],
            required: ["format"]
        )
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let format = try arguments.requiredString("format")
        guard format == "markdown" || format == "json" else {
            return .failure("Unsupported format '\(format)'. Use 'markdown' or 'json'.")
        }
        let conversationId = arguments.optionalString("conversationId").flatMap { UUID(uuidString: $0) }

        let services = AppServices.shared
        guard let container = services.modelContainer else {
            return .failure("Conversation storage is not available.")
        }
        let context = container.mainContext

        let descriptor = FetchDescriptor<ConversationSession>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let sessions = (try? context.fetch(descriptor)) ?? []
        guard !sessions.isEmpty else {
            return .failure("No conversations to export.")
        }

        let session: ConversationSession
        if let conversationId, let found = sessions.first(where: { $0.id == conversationId }) {
            session = found
        } else if let activeID = services.activeConversationID, let found = sessions.first(where: { $0.id == activeID }) {
            session = found
        } else {
            session = sessions[0]
        }

        let messages = session.loadMessages()
        let visible = messages.filter { $0.role == .user || $0.role == .assistant }

        let fileURL: URL
        switch format {
        case "markdown":
            let content = buildMarkdown(session: session, messages: visible)
            fileURL = try writeFile(name: "steve-export-\(session.id.uuidString.prefix(8)).md", data: Data(content.utf8))
        case "json":
            let content = buildJSON(session: session, messages: visible)
            fileURL = try writeFile(name: "steve-export-\(session.id.uuidString.prefix(8)).json", data: content)
        default:
            return .failure("Unsupported format.")
        }

        return .success(
            "Conversation '\(session.title)' exported to \(fileURL.path).",
            metadata: [
                "format": format,
                "conversationId": session.id.uuidString,
                "title": session.title,
                "messageCount": String(visible.count),
                "filePath": fileURL.path
            ]
        )
    }

    private func buildMarkdown(session: ConversationSession, messages: [ChatMessage]) -> String {
        var lines: [String] = []
        lines.append("# Steve Conversation Export")
        lines.append("")
        lines.append("**Title:** \(session.title)")
        lines.append("**Created:** \(session.createdAt.formatted(date: .abbreviated, time: .shortened))")
        lines.append("**Updated:** \(session.updatedAt.formatted(date: .abbreviated, time: .shortened))")
        lines.append("**Messages:** \(messages.count)")
        lines.append("")
        lines.append("---")
        lines.append("")

        for message in messages {
            let role = message.role == .user ? "You" : "Steve"
            let timestamp = message.createdAt.formatted(date: .omitted, time: .shortened)
            lines.append("## \(role) — \(timestamp)")
            lines.append("")
            lines.append(message.content)
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private func buildJSON(session: ConversationSession, messages: [ChatMessage]) -> Data {
        let export: [String: Any] = [
            "conversationId": session.id.uuidString,
            "title": session.title,
            "createdAt": session.createdAt.timeIntervalSince1970,
            "updatedAt": session.updatedAt.timeIntervalSince1970,
            "messages": messages.map { message in
                [
                    "id": message.id.uuidString,
                    "role": message.role.rawValue,
                    "content": message.content,
                    "createdAt": message.createdAt.timeIntervalSince1970
                ]
            }
        ]
        return (try? JSONSerialization.data(withJSONObject: export, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private func writeFile(name: String, data: Data) throws -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let url = documents.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }
}
