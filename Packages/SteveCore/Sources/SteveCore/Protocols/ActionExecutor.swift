import Foundation

/// Outcome of a system action such as opening an app or presenting a compose sheet.
public struct ActionResult: Sendable, Equatable {
    public var success: Bool
    public var message: String

    public init(success: Bool, message: String) {
        self.success = success
        self.message = message
    }

    public static func success(_ message: String) -> ActionResult {
        ActionResult(success: true, message: message)
    }

    public static func failure(_ message: String) -> ActionResult {
        ActionResult(success: false, message: message)
    }
}

/// Platform-specific actions used by tools. The app injects a system implementation;
/// packages use a URL-scheme fallback when no executor is provided.
public protocol ActionExecutor: Sendable {
    @MainActor func openApplication(named name: String) async -> ActionResult
    @MainActor func openURL(_ url: URL) async -> ActionResult
    @MainActor func composeEmail(to recipients: [String], subject: String, body: String) async -> ActionResult
    @MainActor func composeMessage(to recipients: [String], body: String) async -> ActionResult
}
