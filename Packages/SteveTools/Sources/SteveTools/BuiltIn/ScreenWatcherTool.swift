#if os(macOS)
import Foundation
import SteveCore

/// Watches the screen for specific text and alerts when it appears.
/// Uses read_screen (OCR) to poll the visible screen. Requires Screen
/// Recording permission.
public struct ScreenWatcherTool: SteveTool {
    public let id = "screen_watcher"
    public let name = "screen_watcher"
    public let description = "Watch the screen for text and get alerted when it appears. Actions: add_watcher (text, alertMessage), list_watchers, remove_watcher (id), toggle_watcher (id), check_watchers (scan screen now). Watchers are checked periodically by the proactive assistant and fire a follow-up notification when matched."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The screen watcher action to run.",
                    enumValues: ["add_watcher", "list_watchers", "remove_watcher", "toggle_watcher", "check_watchers"]
                ),
                "text": .string("Text to watch for on screen."),
                "alertMessage": .string("Message to show when the text is detected."),
                "id": .string("Watcher id for remove_watcher or toggle_watcher.")
            ],
            required: ["action"]
        )
    }

    private let store: ScreenWatcherStore

    public init(store: ScreenWatcherStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "add_watcher":
            return addWatcher(arguments)
        case "list_watchers":
            return listWatchers()
        case "remove_watcher":
            return removeWatcher(arguments)
        case "toggle_watcher":
            return toggleWatcher(arguments)
        case "check_watchers":
            return try await checkWatchers()
        default:
            return .failure("Unknown screen watcher action '\(action)'. Use add_watcher, list_watchers, remove_watcher, toggle_watcher, or check_watchers.")
        }
    }

    private func addWatcher(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let text = arguments.optionalString("text"),
              !text.isEmpty else {
            return .failure("add_watcher needs a non-empty text.")
        }
        let alertMessage = arguments.optionalString("alertMessage") ?? "Screen watcher triggered: \(text)"
        guard let watcher = store.addWatcher(text: text, alertMessage: alertMessage) else {
            return .failure("Could not add watcher.")
        }
        return .success(
            "Watching for '\(watcher.text)' on screen. Will alert: \(watcher.alertMessage)",
            metadata: ["id": watcher.id.uuidString, "text": watcher.text]
        )
    }

    private func listWatchers() -> ToolOutput {
        let watchers = store.allWatchers
        guard !watchers.isEmpty else {
            return .success("No screen watchers yet. Add one with add_watcher.", metadata: ["count": "0"])
        }
        var lines: [String] = ["Screen watchers:"]
        for (index, watcher) in watchers.enumerated() {
            let status = watcher.isEnabled ? "enabled" : "disabled"
            let lastTriggered = watcher.lastTriggered.map { " (last: \($0.formatted(date: .abbreviated, time: .shortened)))" } ?? ""
            lines.append("\(index + 1). '\(watcher.text)' → \(watcher.alertMessage) [\(status)]\(lastTriggered)")
        }
        return .success(
            lines.joined(separator: "\n"),
            metadata: ["count": String(watchers.count)]
        )
    }

    private func removeWatcher(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawID = arguments.optionalString("id"),
              let id = UUID(uuidString: rawID) else {
            return .failure("remove_watcher needs a valid watcher id.")
        }
        guard store.removeWatcher(id: id) else {
            return .failure("Watcher '\(rawID)' not found.")
        }
        return .success("Removed screen watcher.", metadata: ["id": rawID])
    }

    private func toggleWatcher(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawID = arguments.optionalString("id"),
              let id = UUID(uuidString: rawID) else {
            return .failure("toggle_watcher needs a valid watcher id.")
        }
        guard store.toggleWatcher(id: id) else {
            return .failure("Watcher '\(rawID)' not found.")
        }
        return .success("Toggled screen watcher.", metadata: ["id": rawID])
    }

    private func checkWatchers() async throws -> ToolOutput {
        let watchers = store.enabledWatchers
        guard !watchers.isEmpty else {
            return .success("No enabled screen watchers.", metadata: ["count": "0"])
        }

        // Read the screen using OCR.
        let macTool = MacComputerUseTool()
        let screenOutput = try await macTool.execute(arguments: ["action": .string("read_screen")])
        guard !screenOutput.isError else {
            return .failure("Could not read screen: \(screenOutput.content)")
        }

        let screenText = screenOutput.content.lowercased()
        var triggered: [ScreenWatcher] = []
        var messages: [String] = []

        for watcher in watchers {
            let needle = watcher.text.lowercased()
            if screenText.contains(needle) {
                triggered.append(watcher)
                messages.append("🔔 \(watcher.alertMessage)")
                store.markTriggered(id: watcher.id)
            }
        }

        if triggered.isEmpty {
            return .success("Screen checked. No watchers matched.", metadata: ["count": "0", "screenTextLength": String(screenText.count)])
        }

        return .success(
            messages.joined(separator: "\n"),
            metadata: ["count": String(triggered.count), "watchers": triggered.map { $0.text }.joined(separator: ",")]
        )
    }
}
#endif