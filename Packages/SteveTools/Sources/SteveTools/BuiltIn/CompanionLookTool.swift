#if os(macOS)
import Foundation
import SteveCore

/// Changes Steve's own 3D look on command: glasses on or off, the black
/// turtleneck, the blue crew-neck shirt, or toggling the outfit. Posts
/// `.steveCompanionAppearance`, which the app handles by updating and saving
/// the avatar configuration.
public struct CompanionLookTool: SteveTool {
    public let id = "steve_look"
    public let name = "steve_look"
    public let description = "Change your own 3D character's look: glasses_on, glasses_off, black_shirt (black turtleneck), blue_shirt (blue crew-neck), or toggle_outfit. Use when the user asks Steve to take off or put on his glasses, change his outfit, or make his shirt blue or black."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "change": .string(
                    "The look change: glasses_on, glasses_off, black_shirt, blue_shirt, or toggle_outfit.",
                    enumValues: SteveCompanionAppearanceChange.allCases.map(\.rawValue)
                )
            ],
            required: ["change"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let raw = (arguments.optionalString("change") ?? arguments.optionalString("look") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            return .failure("Missing change. Use glasses_on, glasses_off, black_shirt, blue_shirt, or toggle_outfit.")
        }
        guard let change = SteveCompanionAppearanceChange.parse(raw) else {
            return .failure("Unknown look change '\(raw)'. Use glasses_on, glasses_off, black_shirt, blue_shirt, or toggle_outfit.")
        }
        await MainActor.run {
            NotificationCenter.default.post(
                name: .steveCompanionAppearance,
                object: nil,
                userInfo: ["change": change.rawValue]
            )
        }
        return .success(change.confirmation, metadata: ["change": change.rawValue])
    }
}
#endif
