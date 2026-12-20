import Foundation

/// A model-requested action that needs explicit user approval before it runs.
/// Steve builds this locally from the tool call arguments, so the prompt shows
/// the exact action instead of the model's description of it.
public struct ToolApprovalRequest: Sendable, Equatable, Identifiable {
    /// One exact value shown in the approval prompt, such as the recipient or the event title.
    public struct Field: Sendable, Equatable, Identifiable {
        public var label: String
        public var value: String

        public var id: String { label }

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public var id: String
    public var toolName: String
    public var title: String
    public var details: [Field]
    public var confirmLabel: String

    public init(
        id: String,
        toolName: String,
        title: String,
        details: [Field],
        confirmLabel: String
    ) {
        self.id = id
        self.toolName = toolName
        self.title = title
        self.details = details
        self.confirmLabel = confirmLabel
    }
}
