#if os(macOS)
import Foundation
import SteveCore

/// Moves Steve's own 3D character on the macOS desktop to a corner or the
/// center. Posts `.steveMoveCompanion`, which the app's desktop companion
/// controller handles by summoning or gliding Steve to that spot.
public struct CompanionMoveTool: SteveTool {
    public let id = "move_steve"
    public let name = "move_steve"
    public let description = "Move your own 3D character, Steve, to a spot on the Mac desktop: the top_left, top_right, bottom_left, or bottom_right corner, or the center. Steve appears there if hidden and glides there if visible. Use when the user asks Steve to move to a corner, go to the center, or stand somewhere on the desktop."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "position": .string(
                    "Where to move Steve: top_left, top_right, bottom_left, bottom_right, or center.",
                    enumValues: SteveCompanionPosition.allCases.map(\.rawValue)
                )
            ],
            required: []
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let raw = arguments.optionalString("position")
            ?? arguments.optionalString("corner")
            ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let position: SteveCompanionPosition
        if trimmed.isEmpty {
            position = .bottomRight
        } else if let parsed = SteveCompanionPosition.parse(trimmed) {
            position = parsed
        } else {
            return .failure("Unknown position '\(raw)'. Use top_left, top_right, bottom_left, bottom_right, or center.")
        }
        let rawValue = position.rawValue
        await MainActor.run {
            NotificationCenter.default.post(
                name: .steveMoveCompanion,
                object: nil,
                userInfo: ["position": rawValue]
            )
        }
        return .success("Moved Steve to the \(position.displayName).", metadata: ["position": position.rawValue])
    }
}
#endif
