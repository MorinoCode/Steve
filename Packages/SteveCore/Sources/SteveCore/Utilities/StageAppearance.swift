import Foundation

/// Day/night look for Steve's stage and app backdrop.
public enum DayNightMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case automatic
    case day
    case night

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: return "Auto"
        case .day: return "Day"
        case .night: return "Night"
        }
    }

    public var detail: String {
        switch self {
        case .automatic: return "Warm daylight from 7:00 to 19:00, then a calm night look."
        case .day: return "Bright studio daylight with a warm key light."
        case .night: return "Dimmed midnight stage with cool blue light and star-like accents."
        }
    }

    /// Resolves the look at a date. Auto uses 07:00–18:59 as day.
    public func isNight(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        switch self {
        case .day:
            return false
        case .night:
            return true
        case .automatic:
            let hour = calendar.component(.hour, from: date)
            return hour < 7 || hour >= 19
        }
    }
}

/// Persists the stage look separately from `AvatarConfig` so existing avatar
/// profiles stay compatible.
public final class StageAppearanceStore: @unchecked Sendable {
    public static let shared = StageAppearanceStore()

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let storageKey: String
    private var memoryMode: DayNightMode = .automatic

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        storageKey: String = "steve.stageLook.v1"
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.storageKey = storageKey
    }

    public func load() -> DayNightMode {
        lock.lock()
        defer { lock.unlock() }
        if let defaults {
            guard let raw = defaults.string(forKey: storageKey),
                  let mode = DayNightMode(rawValue: raw) else { return .automatic }
            return mode
        }
        return memoryMode
    }

    public func save(_ mode: DayNightMode) {
        lock.lock()
        if let defaults {
            defaults.set(mode.rawValue, forKey: storageKey)
        } else {
            memoryMode = mode
        }
        lock.unlock()
        NotificationCenter.default.post(name: .steveStageAppearanceChanged, object: nil)
    }
}

public extension Notification.Name {
    /// Posted when the day/night stage look changes.
    static let steveStageAppearanceChanged = Notification.Name("com.steve.assistant.stageAppearanceChanged")
}
