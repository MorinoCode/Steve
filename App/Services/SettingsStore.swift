import Foundation
import SteveCore
import SwiftUI

/// Persists user preferences that are not stored in SwiftData or the Keychain.
@MainActor
final class SettingsStore {
    private let defaults = UserDefaults.standard
    private let aiSettingsKey = "steve.aiSettings"
    private let onboardingKey = "steve.onboardingCompleted"
    private let wakeWordKey = "steve.wakeWordEnabled"
    private let asksBeforeActionsKey = "steve.asksBeforeActions"
    private let webSearchEndpointKey = "steve.webSearchEndpoint"
    private let speechLanguageKey = "steve.speechLanguage"
    private let highContrastKey = "steve.highContrastEnabled"
    private let desktopCompanionOpacityKey = "steve.desktopCompanionOpacity"
    private let focusModeKey = "steve.focusModeEnabled"
    private let cloudSyncKey = "steve.cloudSyncEnabled"
    private let clearedConversationKey = "steve.clearedConversationAt"
    private let lastMorningBriefingKey = "steve.lastMorningBriefing"
    private let lastEveningBriefingKey = "steve.lastEveningBriefing"
    private let switchControlKey = "steve.switchControlEnabled"
    private let switchControlScanningKey = "steve.switchControlScanningEnabled"
    private let switchControlScanSpeedKey = "steve.switchControlScanSpeed"
    private let visualSoundIndicatorsKey = "steve.visualSoundIndicatorsEnabled"
    private let hearingAidRoutingKey = "steve.hearingAidRoutingEnabled"

    func loadAISettings() -> AISettings {
        guard let data = defaults.data(forKey: aiSettingsKey),
              let settings = try? JSONDecoder().decode(AISettings.self, from: data) else {
            return .default
        }
        return settings
    }

    func saveAISettings(_ settings: AISettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: aiSettingsKey)
        }
    }

    var onboardingCompleted: Bool {
        get { defaults.bool(forKey: onboardingKey) }
        set { defaults.set(newValue, forKey: onboardingKey) }
    }

    /// Defaults to on so saying "Steve" or "Hey Steve" wakes Steve while the app
    /// is open (iOS) or running (Mac). Users can turn it off in Settings.
    var wakeWordEnabled: Bool {
        get { defaults.object(forKey: wakeWordKey) == nil ? true : defaults.bool(forKey: wakeWordKey) }
        set { defaults.set(newValue, forKey: wakeWordKey) }
    }

    var webSearchEndpoint: String {
        get { defaults.string(forKey: webSearchEndpointKey) ?? "" }
        set { defaults.set(newValue, forKey: webSearchEndpointKey) }
    }

    /// Defaults to on so model-requested actions ask before they run.
    var asksBeforeActions: Bool {
        get { defaults.object(forKey: asksBeforeActionsKey) == nil ? true : defaults.bool(forKey: asksBeforeActionsKey) }
        set { defaults.set(newValue, forKey: asksBeforeActionsKey) }
    }

    /// Opacity of the macOS desktop companion window in `0.3...1.0`.
    /// Defaults to fully visible.
    var desktopCompanionOpacity: Double {
        get {
            guard defaults.object(forKey: desktopCompanionOpacityKey) != nil else { return 1.0 }
            return min(max(defaults.double(forKey: desktopCompanionOpacityKey), 0.3), 1.0)
        }
        set {
            defaults.set(min(max(newValue, 0.3), 1.0), forKey: desktopCompanionOpacityKey)
        }
    }

    /// Focus Mode hides Steve's on-screen character (desktop companion and
    /// in-app stage) while voice, wake word, and shortcuts keep working.
    var focusModeEnabled: Bool {
        get { defaults.bool(forKey: focusModeKey) }
        set { defaults.set(newValue, forKey: focusModeKey) }
    }

    /// Sync memory, preferences, and the active conversation through iCloud.
    /// Defaults to on; tests and UI-test mode keep it off.
    var cloudSyncEnabled: Bool {
        get { defaults.object(forKey: cloudSyncKey) == nil ? true : defaults.bool(forKey: cloudSyncKey) }
        set { defaults.set(newValue, forKey: cloudSyncKey) }
    }

    /// When the user clears the visible chat, older sessions stay in History but
    /// are not restored into the chat automatically.
    var clearedConversationAt: Date? {
        get {
            guard defaults.object(forKey: clearedConversationKey) != nil else { return nil }
            return Date(timeIntervalSince1970: defaults.double(forKey: clearedConversationKey))
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: clearedConversationKey)
            } else {
                defaults.removeObject(forKey: clearedConversationKey)
            }
        }
    }

    var lastMorningBriefing: Date? {
        get {
            guard defaults.object(forKey: lastMorningBriefingKey) != nil else { return nil }
            return Date(timeIntervalSince1970: defaults.double(forKey: lastMorningBriefingKey))
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: lastMorningBriefingKey)
            } else {
                defaults.removeObject(forKey: lastMorningBriefingKey)
            }
        }
    }

    var lastEveningBriefing: Date? {
        get {
            guard defaults.object(forKey: lastEveningBriefingKey) != nil else { return nil }
            return Date(timeIntervalSince1970: defaults.double(forKey: lastEveningBriefingKey))
        }
        set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: lastEveningBriefingKey)
            } else {
                defaults.removeObject(forKey: lastEveningBriefingKey)
            }
        }
    }

    /// Language used for speech recognition. Replies follow the language of
    /// each message, and Persian replies use an Apple Persian voice.
    var speechLanguage: SpeechLanguage {
        get {
            guard let raw = defaults.string(forKey: speechLanguageKey),
                  let language = SpeechLanguage(rawValue: raw) else { return .english }
            return language
        }
        set {
            defaults.set(newValue.rawValue, forKey: speechLanguageKey)
        }
    }

    /// High contrast mode increases border and text contrast for accessibility.
    var highContrastEnabled: Bool {
        get { defaults.bool(forKey: highContrastKey) }
        set { defaults.set(newValue, forKey: highContrastKey) }
    }

    /// Switch Control lets users with limited mobility operate Steve using
    /// adaptive switches.
    var switchControlEnabled: Bool {
        get { defaults.bool(forKey: switchControlKey) }
        set { defaults.set(newValue, forKey: switchControlKey) }
    }

    /// Whether auto-scanning through interactive elements is active.
    var switchControlScanningEnabled: Bool {
        get { defaults.bool(forKey: switchControlScanningKey) }
        set { defaults.set(newValue, forKey: switchControlScanningKey) }
    }

    /// Auto-scan speed in seconds per item.
    var switchControlScanSpeed: Double {
        get {
            guard defaults.object(forKey: switchControlScanSpeedKey) != nil else { return 2.0 }
            return min(max(defaults.double(forKey: switchControlScanSpeedKey), 0.5), 5.0)
        }
        set {
            defaults.set(min(max(newValue, 0.5), 5.0), forKey: switchControlScanSpeedKey)
        }
    }

    /// Visual sound indicators (flashing borders, subtitles) for Deaf/HoH users.
    var visualSoundIndicatorsEnabled: Bool {
        get { defaults.bool(forKey: visualSoundIndicatorsKey) }
        set { defaults.set(newValue, forKey: visualSoundIndicatorsKey) }
    }

    /// Route audio to hearing devices (MFi hearing aids/AirPods).
    var hearingAidRoutingEnabled: Bool {
        get { defaults.bool(forKey: hearingAidRoutingKey) }
        set { defaults.set(newValue, forKey: hearingAidRoutingKey) }
    }
}

extension Notification.Name {
    /// Posted when the avatar appears or disappears so the macOS panel can follow it.
    static let steveAvatarVisibilityChanged = Notification.Name("com.steve.assistant.avatarVisibilityChanged")
}
