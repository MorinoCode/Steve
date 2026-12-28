import Foundation
import SteveCore

/// Local knowledge base tool. Steve can answer questions from files and text
/// the user has saved on this device. Nothing leaves the device.
public struct KnowledgeBaseTool: SteveTool {
    public let id = "knowledge_base"
    public let name = "knowledge_base"
    public let description = "Search and manage Steve's local knowledge base. Actions: add_file (save text content from a file or paste), ask_about (search saved knowledge and return matching chunks with sources), list_files (list all saved items), remove_file (delete one saved item by id). All knowledge stays on this device."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The knowledge base action to run.",
                    enumValues: ["add_file", "ask_about", "list_files", "remove_file"]
                ),
                "title": .string("Title for a new knowledge item (required for add_file)."),
                "content": .string("Text content to save (required for add_file)."),
                "file_path": .string("Optional path to the original file on this Mac."),
                "query": .string("Search query for ask_about."),
                "id": .string("Item id for remove_file.")
            ],
            required: ["action"]
        )
    }

    private let store: KnowledgeBaseStore

    public init(store: KnowledgeBaseStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "add_file":
            return addFile(arguments)
        case "ask_about":
            return askAbout(arguments)
        case "list_files":
            return listFiles()
        case "remove_file":
            return removeFile(arguments)
        default:
            return .failure("Unknown knowledge base action '\(action)'. Use add_file, ask_about, list_files, or remove_file.")
        }
    }

    private func addFile(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let title = arguments.optionalString("title"),
              !title.isEmpty else {
            return .failure("add_file needs a non-empty title.")
        }
        guard let content = arguments.optionalString("content"),
              !content.isEmpty else {
            return .failure("add_file needs non-empty content.")
        }
        let filePath = arguments.optionalString("file_path")
        guard let item = store.addItem(title: title, source: "file", content: content, filePath: filePath) else {
            return .failure("A knowledge item named '\(title)' already exists.")
        }
        return .success(
            "Saved '\(item.title)' to the knowledge base.",
            metadata: [
                "id": item.id.uuidString,
                "title": item.title,
                "contentChars": String(item.content.count),
                "source": item.source
            ]
        )
    }

    private func askAbout(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let query = arguments.optionalString("query"),
              !query.isEmpty else {
            return .failure("ask_about needs a non-empty query.")
        }
        let results = store.search(query: query, limit: 8)
        guard !results.isEmpty else {
            return .success("I don't have any saved knowledge about '\(query)'. Add some with add_file first.")
        }

        var lines: [String] = ["From your saved knowledge:"]
        var metadata: [String: String] = [:]
        for (index, item) in results.enumerated() {
            let excerpt = String(item.content.prefix(500))
            lines.append("\(index + 1). \(item.title): \(excerpt)")
            metadata["item_\(index + 1)_id"] = item.id.uuidString
            metadata["item_\(index + 1)_title"] = item.title
            metadata["item_\(index + 1)_source"] = item.source
        }
        lines.append("")
        lines.append("Use the source titles above when you refer to this information in your answer.")
        return .success(
            lines.joined(separator: "\n"),
            metadata: metadata.merging(["count": String(results.count)]) { _, new in new }
        )
    }

    private func listFiles() -> ToolOutput {
        let items = store.allItems
        guard !items.isEmpty else {
            return .success("Your knowledge base is empty. Add items with add_file.")
        }
        var lines: [String] = ["Saved knowledge items:"]
        var metadata: [String: String] = [:]
        for (index, item) in items.enumerated() {
            let sourceLabel = item.source == "file" ? "file" : "text"
            lines.append("\(index + 1). \(item.title) (\(sourceLabel)) — \(item.content.count) chars")
            metadata["item_\(index + 1)_id"] = item.id.uuidString
            metadata["item_\(index + 1)_title"] = item.title
        }
        return .success(
            lines.joined(separator: "\n"),
            metadata: metadata.merging(["count": String(items.count)]) { _, new in new }
        )
    }

    private func removeFile(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawID = arguments.optionalString("id"),
              let id = UUID(uuidString: rawID) else {
            return .failure("remove_file needs a valid item id.")
        }
        guard store.removeItem(id: id) else {
            return .failure("I couldn't find a knowledge item with id '\(rawID)'.")
        }
        return .success("Removed knowledge item '\(rawID)'.", metadata: ["id": rawID])
    }
}
