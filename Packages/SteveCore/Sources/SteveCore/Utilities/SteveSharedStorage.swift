import Foundation

public extension Notification.Name {
    /// Posted when an AppIntent or deep link enqueues a prompt for Steve.
    static let stevePendingPrompt = Notification.Name("com.steve.assistant.pendingPrompt")
    /// Posted when an AppIntent or Control Center control asks Steve to start listening.
    static let steveStartListening = Notification.Name("com.steve.assistant.startListening")
    /// Posted by the macOS menu bar item to toggle the floating Steve panel.
    static let steveToggleAssistant = Notification.Name("com.steve.assistant.toggleAssistant")
    /// Posted when the user calls Steve to appear on the macOS desktop.
    static let steveCallCompanion = Notification.Name("com.steve.assistant.callCompanion")
    /// Posted after onboarding finishes so the macOS desktop companion can appear.
    static let steveOnboardingCompleted = Notification.Name("com.steve.assistant.onboardingCompleted")
    /// Posted by the `move_steve` tool; `userInfo["position"]` holds a
    /// `SteveCompanionPosition` raw value.
    static let steveMoveCompanion = Notification.Name("com.steve.assistant.moveCompanion")
    /// Posted by the `steve_action` tool; `userInfo["action"]` holds a
    /// `SteveCompanionAction` raw value.
    static let steveCompanionAction = Notification.Name("com.steve.assistant.companionAction")
    /// Posted by the `steve_look` tool; `userInfo["change"]` holds a
    /// `SteveCompanionAppearanceChange` raw value.
    static let steveCompanionAppearance = Notification.Name("com.steve.assistant.companionAppearance")
    /// Posted after Focus Mode changes; `userInfo["enabled"]` holds a Bool.
    static let steveFocusModeChanged = Notification.Name("com.steve.assistant.focusModeChanged")
    /// Posted by the `timer` tool when a timer or alarm fires. `userInfo`
    /// holds `"id"`, `"kind"` (timer or alarm), and `"label"` strings.
    static let steveTimerFired = Notification.Name("com.steve.assistant.timerFired")
}

/// Lightweight shared state between the app, widgets, controls, and App Intents.
/// Uses the App Group when available and falls back to standard defaults.
public enum SteveSharedStorage {
    public static let appGroupID = "group.com.steve.assistant.shared"
    private static let pendingPromptKey = "steve.pendingPrompt"
    private static let startListeningKey = "steve.startListeningRequested"
    private static let askScheme = "steve"

    /// True when the app runs under UI-test launch arguments (DEBUG builds only).
    /// UI tests use an isolated defaults suite so they never touch real shared
    /// requests, widget snapshots, or queued Share Sheet items.
    static var isUITestMode: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "steve.uiTestMode")
        #else
        false
        #endif
    }

    public static func sharedDefaults() -> UserDefaults {
        if isUITestMode {
            return UserDefaults(suiteName: "steve.uitest.shared") ?? .standard
        }
        return UserDefaults(suiteName: appGroupID) ?? .standard
    }

    public static func enqueuePrompt(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let defaults = sharedDefaults()
        defaults.set(trimmed, forKey: pendingPromptKey)
        defaults.synchronize()
    }

    public static func consumePendingPrompt() -> String? {
        let defaults = sharedDefaults()
        guard let text = defaults.string(forKey: pendingPromptKey), !text.isEmpty else {
            return nil
        }
        defaults.removeObject(forKey: pendingPromptKey)
        defaults.synchronize()
        return text
    }

    public static func requestStartListening() {
        let defaults = sharedDefaults()
        defaults.set(true, forKey: startListeningKey)
        defaults.synchronize()
    }

    public static func consumeStartListeningRequest() -> Bool {
        let defaults = sharedDefaults()
        let requested = defaults.bool(forKey: startListeningKey)
        if requested {
            defaults.removeObject(forKey: startListeningKey)
            defaults.synchronize()
        }
        return requested
    }

    /// `steve://ask?q=...` deep link used by widgets, Shortcuts, and Siri.
    public static func askURL(for prompt: String) -> URL? {
        var components = URLComponents()
        components.scheme = askScheme
        components.host = "ask"
        components.queryItems = [URLQueryItem(name: "q", value: prompt)]
        return components.url
    }

    /// `steve://open` deep link that opens Steve ready to listen.
    public static func openURL() -> URL? {
        URL(string: "\(askScheme)://open")
    }

    /// Extracts a prompt from a `steve://ask?q=...` URL.
    public static func prompt(from url: URL) -> String? {
        guard url.scheme == askScheme, url.host == "ask" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let value = components?.queryItems?.first(where: { $0.name == "q" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    /// True when the URL asks Steve to open and start listening.
    public static func isOpenRequest(_ url: URL) -> Bool {
        url.scheme == askScheme && url.host == "open"
    }
}
