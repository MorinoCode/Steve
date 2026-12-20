#if os(macOS)
import Foundation
import SteveCore

/// Runs an action for Steve's own 3D character on the macOS desktop, such as
/// jumping, spinning, dancing, sitting, standing, hiding, coming to the center,
/// going near the front window, or changing size. Posts `.steveCompanionAction`,
/// which the app's desktop companion controller handles.
public struct CompanionActionTool: SteveTool {
    public let id = "steve_action"
    public let name = "steve_action"
    public let description = "Make your own 3D character, Steve, act on the Mac desktop. Actions: jump, spin (turn around), dance, sit, stand, hide, come_here, go_to_window, bigger, smaller. Use when the user asks Steve to jump, turn around, dance, sit down, stand up, hide, come here, go to the window, or get bigger or smaller."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The action for Steve: jump, spin, dance, sit, stand, hide, come_here, go_to_window, bigger, or smaller.",
                    enumValues: SteveCompanionAction.allCases.map(\.rawValue)
                )
            ],
            required: ["action"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let raw = (arguments.optionalString("action") ?? arguments.optionalString("name") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            return .failure("Missing action. Use jump, spin, dance, sit, stand, hide, come_here, go_to_window, bigger, or smaller.")
        }
        guard let action = SteveCompanionAction.parse(raw) else {
            return .failure("Unknown action '\(raw)'. Use jump, spin, dance, sit, stand, hide, come_here, go_to_window, bigger, or smaller.")
        }
        await MainActor.run {
            NotificationCenter.default.post(
                name: .steveCompanionAction,
                object: nil,
                userInfo: ["action": action.rawValue]
            )
        }
        return .success(action.confirmation, metadata: ["action": action.rawValue])
    }
}
#endif
