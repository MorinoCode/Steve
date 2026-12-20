import Foundation
import SteveCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// System Settings panes that can be opened by name or voice command.
public enum SystemSettingsDestination: String, CaseIterable, Sendable {
    case app
    case general
    case wifi
    case bluetooth
    case network
    case display
    case sound
    case notifications
    case focus
    case keyboard
    case mouse
    case battery
    case privacy
    case accessibility
    case appearance
    case wallpaper
    case dateTime
    case softwareUpdate
    case storage
    case microphone
    case speechRecognition
    case screenRecording
    case accessibilityControl

    public var title: String {
        switch self {
        case .app: return "Steve Settings"
        case .general: return "System Settings"
        case .wifi: return "Wi-Fi settings"
        case .bluetooth: return "Bluetooth settings"
        case .network: return "Network settings"
        case .display: return "Display settings"
        case .sound: return "Sound settings"
        case .notifications: return "Notifications settings"
        case .focus: return "Focus settings"
        case .keyboard: return "Keyboard settings"
        case .mouse: return "Mouse settings"
        case .battery: return "Battery settings"
        case .privacy: return "Privacy & Security settings"
        case .accessibility: return "Accessibility settings"
        case .appearance: return "Appearance settings"
        case .wallpaper: return "Wallpaper settings"
        case .dateTime: return "Date & Time settings"
        case .softwareUpdate: return "Software Update settings"
        case .storage: return "Storage settings"
        case .microphone: return "Microphone privacy settings"
        case .speechRecognition: return "Speech Recognition privacy settings"
        case .screenRecording: return "Screen Recording privacy settings"
        case .accessibilityControl: return "Accessibility privacy settings"
        }
    }

    /// macOS System Settings URL for this pane.
    public var macSettingsURL: URL? {
        let identifier: String
        switch self {
        case .app, .general: identifier = "x-apple.systempreferences:com.apple.systempreferences"
        case .wifi: identifier = "x-apple.systempreferences:com.apple.wifi-settings.extension"
        case .bluetooth: identifier = "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension"
        case .network: identifier = "x-apple.systempreferences:com.apple.Network-Settings.extension"
        case .display: identifier = "x-apple.systempreferences:com.apple.Displays-Settings.extension"
        case .sound: identifier = "x-apple.systempreferences:com.apple.Sound-Settings.extension"
        case .notifications: identifier = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        case .focus: identifier = "x-apple.systempreferences:com.apple.Focus-Settings.extension"
        case .keyboard: identifier = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        case .mouse: identifier = "x-apple.systempreferences:com.apple.Mouse-Settings.extension"
        case .battery: identifier = "x-apple.systempreferences:com.apple.Battery-Settings.extension"
        case .privacy: identifier = "x-apple.systempreferences:com.apple.preference.security?Privacy"
        case .accessibility: identifier = "x-apple.systempreferences:com.apple.preference.universalaccess"
        case .appearance: identifier = "x-apple.systempreferences:com.apple.Appearance-Settings.extension"
        case .wallpaper: identifier = "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"
        case .dateTime: identifier = "x-apple.systempreferences:com.apple.Date-Time-Settings.extension"
        case .softwareUpdate: identifier = "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"
        case .storage: identifier = "x-apple.systempreferences:com.apple.settings.Storage"
        case .microphone: identifier = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .speechRecognition: identifier = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
        case .screenRecording: identifier = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .accessibilityControl: identifier = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        }
        return URL(string: identifier)
    }

    /// Resolves an English, Persian, or Finglish pane query to a destination.
    public static func match(_ raw: String) -> SystemSettingsDestination? {
        var normalized = raw
            .lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"[^a-z0-9\s]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !normalized.isEmpty else { return nil }
        if normalized.hasPrefix("the ") { normalized.removeFirst(4) }
        for suffix in [" settings", " preferences", " setting", " preference", " pane"] {
            if normalized.hasSuffix(suffix) {
                normalized.removeLast(suffix.count)
            }
        }
        normalized = normalized.trimmingCharacters(in: .whitespaces)
        if normalized.isEmpty { return .general }

        if let exact = aliasMap[normalized] { return exact }
        // Check the longest aliases first so "accessibility control" wins over "accessibility".
        let keys = aliasMap.keys.sorted { $0.count > $1.count }
        for key in keys where key.count >= 4 && normalized.contains(key) {
            return aliasMap[key]
        }
        return nil
    }

    private static let aliasMap: [String: SystemSettingsDestination] = [
        "app": .app,
        "steve": .app,
        "steve settings": .app,
        "this app": .app,
        "general": .general,
        "system": .general,
        "about": .general,
        "wifi": .wifi,
        "wi fi": .wifi,
        "wireless": .wifi,
        "internet": .wifi,
        "network": .network,
        "bluetooth": .bluetooth,
        "bt": .bluetooth,
        "display": .display,
        "displays": .display,
        "monitor": .display,
        "brightness": .display,
        "screen settings": .display,
        "sound": .sound,
        "audio": .sound,
        "volume": .sound,
        "speaker": .sound,
        "notifications": .notifications,
        "notification": .notifications,
        "focus": .focus,
        "do not disturb": .focus,
        "dnd": .focus,
        "keyboard": .keyboard,
        "mouse": .mouse,
        "trackpad": .mouse,
        "pointer": .mouse,
        "battery": .battery,
        "power": .battery,
        "privacy": .privacy,
        "security": .privacy,
        "privacy and security": .privacy,
        "accessibility": .accessibility,
        "appearance": .appearance,
        "dark mode": .appearance,
        "theme": .appearance,
        "wallpaper": .wallpaper,
        "background": .wallpaper,
        "date and time": .dateTime,
        "date": .dateTime,
        "time": .dateTime,
        "clock": .dateTime,
        "software update": .softwareUpdate,
        "updates": .softwareUpdate,
        "update": .softwareUpdate,
        "storage": .storage,
        "disk": .storage,
        "macintosh hd": .storage,
        "microphone": .microphone,
        "mic": .microphone,
        "speech recognition": .speechRecognition,
        "speech": .speechRecognition,
        "screen recording": .screenRecording,
        "screen capture": .screenRecording,
        "accessibility control": .accessibilityControl,
        "post event": .accessibilityControl,
    ]
}

/// Opens a macOS System Settings pane by name, or the app's settings page on iOS.
public struct SystemSettingsTool: SteveTool {
    public let id = "system_settings"
    public let name = "open_settings"
    public let description = "Open a macOS System Settings pane by name (Wi-Fi, Bluetooth, Network, Display, Sound, Notifications, Focus, Keyboard, Mouse, Battery, Privacy & Security, Accessibility, Appearance, Wallpaper, Date & Time, Software Update, Storage) or open Steve's own settings screen on iPhone and iPad."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "pane": .string(
                    "Settings pane to open, for example wifi, bluetooth, display, sound, notifications, focus, keyboard, battery, privacy, accessibility, appearance, wallpaper, software_update, date_time, network, storage, microphone, speech_recognition, screen_recording, accessibility_control, or app.",
                    enumValues: SystemSettingsDestination.allCases.map(\.rawValue)
                )
            ],
            required: ["pane"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let pane = try arguments.requiredString("pane")
        guard let destination = SystemSettingsDestination.match(pane) else {
            return .failure("I don't know that settings pane. Try Wi-Fi, Bluetooth, Display, Sound, Notifications, Keyboard, or Privacy.")
        }
        #if os(iOS)
        let opened = await Self.openAppSettingsOnMain()
        return opened
            ? .success("Opened Steve's settings.", metadata: ["pane": destination.rawValue])
            : .failure("I couldn't open Settings.")
        #elseif os(macOS)
        guard let url = destination.macSettingsURL else {
            return .failure("I couldn't find that settings pane.")
        }
        let opened = await Self.openOnMain(url)
        return opened
            ? .success("Opened \(destination.title).", metadata: ["pane": destination.rawValue])
            : .failure("I couldn't open \(destination.title).")
        #else
        return .failure("Opening settings is not supported on this platform.")
        #endif
    }

    #if os(iOS)
    @MainActor
    private static func openAppSettingsOnMain() async -> Bool {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return false }
        return await UIApplication.shared.open(url)
    }
    #elseif os(macOS)
    @MainActor
    private static func openOnMain(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
    #endif
}
