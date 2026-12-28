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
    case now_playing
    case volume

    public var confirmation: String {
        switch self {
        case .play, .pause, .toggle, .stop:
            return "Toggled music playback."
        case .next:
            return "Skipped to the next track."
        case .previous:
            return "Went back to the previous track."
        case .now_playing:
            return "Now playing information retrieved."
        case .volume:
            return "Volume adjusted."
        }
    }
}

/// Controls the system's now-playing music from a simple spoken command
/// ("play music", "pause music", "next track", "what's playing", "volume 50").
public struct MediaControlTool: SteveTool {
    public let id = "media_control"
    public let name = "media_control"
    public let description = "Control music and other media playback on this device: play, pause, toggle play/pause, next track, previous track, stop, show now-playing info, or adjust volume. Use for commands like \"pause the music\" or \"next song\" or \"what is playing\"."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Playback action to send to the current media app.",
                    enumValues: MediaControlAction.allCases.map(\.rawValue)
                ),
                "volume": .number("Volume level from 0 to 100, used with the volume action.")
            ],
            required: ["action"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let rawAction = try arguments.requiredString("action").lowercased()
        guard let action = MediaControlAction(rawValue: rawAction) else {
            return .failure("Unknown media action '\(rawAction)'. Use play, pause, toggle, next, previous, stop, now_playing, or volume.")
        }

        switch action {
        case .now_playing:
            return nowPlayingInfo()
        case .volume:
            let level = arguments.optionalInt("volume") ?? 50
            return setVolume(level)
        default:
            return try playbackAction(action)
        }
    }

    // MARK: - Playback actions

    private func playbackAction(_ action: MediaControlAction) throws -> ToolOutput {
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
        default:
            return .failure("Action '\(action)' is not supported on macOS media keys.")
        }
        for key in keys {
            Self.postMediaKey(key)
        }
        return .success(action.confirmation, metadata: ["action": action.rawValue])
        #elseif os(iOS)
        let confirmation = Self.performOnMain(action)
        return .success(confirmation, metadata: ["action": action.rawValue])
        #else
        return .failure("Media control is not supported on this platform.")
        #endif
    }

    // MARK: - Now playing info

    private func nowPlayingInfo() -> ToolOutput {
        #if os(iOS)
        let player = MPMusicPlayerController.systemMusicPlayer
        let item = player.nowPlayingItem
        guard let item else {
            return .success("Nothing is playing right now.", metadata: ["playing": "false"])
        }
        let title = item.title ?? "Unknown title"
        let artist = item.artist ?? "Unknown artist"
        let album = item.albumTitle ?? "Unknown album"
        let playbackState = player.playbackState
        let stateText: String
        switch playbackState {
        case .playing: stateText = "playing"
        case .paused: stateText = "paused"
        case .stopped: stateText = "stopped"
        default: stateText = "unknown"
        }
        return .success(
            "Now playing: \"\(title)\" by \(artist) from \(album). State: \(stateText).",
            metadata: [
                "title": title,
                "artist": artist,
                "album": album,
                "state": stateText,
                "playing": playbackState == .playing ? "true" : "false"
            ]
        )
        #elseif os(macOS)
        // macOS: use AppleScript to query Music.app now-playing item.
        let script = """
        tell application "Music"
            if player state is playing or player state is paused then
                set t to name of current track
                set a to artist of current track
                set al to album of current track
                return t & "|" & a & "|" & al & "|" & (player state as string)
            else
                return "nothing"
            end if
        end tell
        """
        var error: NSDictionary?
        guard let scriptObject = NSAppleScript(source: script) else {
            return .failure("Could not create AppleScript for Music.app.")
        }
        let output = scriptObject.executeAndReturnError(&error)
        if let error {
            return .failure("Could not query Music.app: \(error)")
        }
        let result = output.stringValue ?? ""
        guard result != "nothing", !result.isEmpty else {
            return .success("Nothing is playing in Music right now.", metadata: ["playing": "false"])
        }
        let parts = result.components(separatedBy: "|")
        guard parts.count >= 3 else {
            return .failure("Unexpected Music response: \(result).")
        }
        let title = parts[0]
        let artist = parts[1]
        let album = parts[2]
        let stateText = parts.count > 3 ? parts[3] : "unknown"
        return .success(
            "Now playing: \"\(title)\" by \(artist) from \(album). State: \(stateText).",
            metadata: [
                "title": title,
                "artist": artist,
                "album": album,
                "state": stateText,
                "playing": stateText == "playing" ? "true" : "false"
            ]
        )
        #else
        return .failure("Now playing info is not supported on this platform.")
        #endif
    }

    // MARK: - Volume

    private func setVolume(_ level: Int) -> ToolOutput {
        let clamped = max(0, min(100, level))
        #if os(iOS)
        let player = MPMusicPlayerController.systemMusicPlayer
        player.volume = Float(clamped) / 100.0
        return .success("Volume set to \(clamped)%.", metadata: ["volume": String(clamped)])
        #elseif os(macOS)
        // macOS: use AppleScript to set Music volume.
        let script = """
        tell application "Music"
            set volume to \(clamped)
        end tell
        """
        var error: NSDictionary?
        guard let scriptObject = NSAppleScript(source: script) else {
            return .failure("Could not create AppleScript for Music.app.")
        }
        let _ = scriptObject.executeAndReturnError(&error)
        if let error {
            return .failure("Could not set Music volume: \(error).")
        }
        return .success("Volume set to \(clamped)%.", metadata: ["volume": String(clamped)])
        #else
        return .failure("Volume control is not supported on this platform.")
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
        default:
            break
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
