import Foundation
import SteveCore
#if os(iOS)
import MediaPlayer
#elseif os(macOS)
import AppKit
import CoreGraphics
#endif

/// Media playback actions that Steve can send to the system now-playing app.
public enum MediaControlAction: String, CaseIterable, Sendable {
    case play
    case pause
    case toggle
    case next
    case previous
    case stop

    public var confirmation: String {
        switch self {
        case .play, .pause, .toggle, .stop:
            return "Toggled music playback."
        case .next:
            return "Skipped to the next track."
        case .previous:
            return "Went back to the previous track."
        }
    }
}

/// Controls the system's now-playing music from a simple spoken command
/// ("play music", "pause music", "next track").
public struct MediaControlTool: SteveTool {
    public let id = "media_control"
    public let name = "media_control"
    public let description = "Control music and other media playback on this device: play, pause, toggle play/pause, next track, previous track, or stop. Use for commands like \"pause the music\" or \"next song\"."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Playback action to send to the current media app.",
                    enumValues: MediaControlAction.allCases.map(\.rawValue)
                )
            ],
            required: ["action"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let rawAction = try arguments.requiredString("action").lowercased()
        guard let action = MediaControlAction(rawValue: rawAction) else {
            return .failure("Unknown media action '\(rawAction)'. Use play, pause, toggle, next, previous, or stop.")
        }
        #if os(macOS)
        guard MacComputerUsePermissions.hasControlAccess else {
            return .failure("Music control needs Accessibility permission. Open Settings, go to Computer Use (Mac), click Request for Accessibility, then try again.")
        }
        let keys: [Int32]
        switch action {
        case .play, .pause, .toggle, .stop:
            keys = [16] // NX_KEYTYPE_PLAY toggles play/pause.
        case .next:
            keys = [19, 19] // Two fast-forward presses skip to the next track.
        case .previous:
            keys = [20, 20] // Two rewind presses go to the previous track.
        }
        for key in keys {
            Self.postMediaKey(key)
        }
        return .success(action.confirmation, metadata: ["action": action.rawValue])
        #elseif os(iOS)
        let confirmation = await Self.performOnMain(action)
        return .success(confirmation, metadata: ["action": action.rawValue])
        #else
        return .failure("Media control is not supported on this platform.")
        #endif
    }

    #if os(iOS)
    @MainActor
    private static func performOnMain(_ action: MediaControlAction) -> String {
        let player = MPMusicPlayerController.systemMusicPlayer
        switch action {
        case .play:
            player.play()
        case .pause, .stop:
            player.pause()
        case .toggle:
            if player.playbackState == .playing {
                player.pause()
            } else {
                player.play()
            }
        case .next:
            player.skipToNextItem()
        case .previous:
            player.skipToPreviousItem()
        }
        return action.confirmation
    }
    #endif

    #if os(macOS)
    /// Posts a system-defined media key event (down + up) through the HID tap.
    private static func postMediaKey(_ key: Int32) {
        let down = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int((key << 16) | 0x0A00),
            data2: -1
        )?.cgEvent
        let up = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int((key << 16) | 0x0B00),
            data2: -1
        )?.cgEvent
        down?.post(tap: .cghidEventTap)
        usleep(15_000)
        up?.post(tap: .cghidEventTap)
    }
    #endif
}
