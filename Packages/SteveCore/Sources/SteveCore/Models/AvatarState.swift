import Foundation

/// A serializable status used by Live Activities and widgets.
public enum SteveActivityStatus: String, Codable, Hashable, Sendable {
    case dormant
    case emerging
    case listening
    case thinking
    case speaking
    case dismissing
}

/// The avatar animation state machine.
public enum AvatarState: Equatable, Sendable {
    case dormant
    /// Ambient companion pose shown while the app is open and no request is active.
    case idle
    case emerging
    case listening
    case thinking
    case speaking(amplitude: Float)
    case dismissing

    public var status: SteveActivityStatus {
        switch self {
        case .dormant, .idle: return .dormant
        case .emerging: return .emerging
        case .listening: return .listening
        case .thinking: return .thinking
        case .speaking: return .speaking
        case .dismissing: return .dismissing
        }
    }

    /// True while the avatar should stay on screen.
    public var isVisible: Bool {
        switch self {
        case .dormant, .dismissing: return false
        case .idle, .emerging, .listening, .thinking, .speaking: return true
        }
    }

    public var amplitude: Float {
        if case .speaking(let amplitude) = self {
            return amplitude
        }
        return 0
    }

    public var statusLabel: String {
        switch self {
        case .dormant, .idle: return "Idle"
        case .emerging: return "Waking up"
        case .listening: return "Listening…"
        case .thinking: return "Thinking…"
        case .speaking: return "Speaking"
        case .dismissing: return "Goodbye"
        }
    }
}
