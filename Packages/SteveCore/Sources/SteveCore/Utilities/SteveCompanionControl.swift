import Foundation

/// Actions Steve's macOS desktop companion can perform on command.
public enum SteveCompanionAction: String, CaseIterable, Hashable, Sendable {
    case jump
    case spin
    case dance
    case sit
    case stand
    case hide
    case comeHere = "come_here"
    case goToWindow = "go_to_window"
    case bigger
    case smaller

    /// Human-readable confirmation used by the `steve_action` tool.
    public var confirmation: String {
        switch self {
        case .jump: return "Jumped."
        case .spin: return "Spun around."
        case .dance: return "Danced."
        case .sit: return "Sat down."
        case .stand: return "Stood up."
        case .hide: return "Hid."
        case .comeHere: return "Came to the center of the screen."
        case .goToWindow: return "Moved near the front window."
        case .bigger: return "Made Steve bigger."
        case .smaller: return "Made Steve smaller."
        }
    }

    /// Parses names like `come_here`, `come-here`, `jump`, or `sit down`.
    public static func parse(_ raw: String) -> SteveCompanionAction? {
        let normalized = raw
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch normalized {
        case "jump", "hop":
            return .jump
        case "spin", "turn", "turn around", "spin around":
            return .spin
        case "dance":
            return .dance
        case "sit", "sit down":
            return .sit
        case "stand", "stand up", "get up":
            return .stand
        case "hide", "disappear", "go away":
            return .hide
        case "come here", "come", "come to me", "come back":
            return .comeHere
        case "go to window", "go to the window", "near window", "window":
            return .goToWindow
        case "bigger", "grow", "larger":
            return .bigger
        case "smaller", "shrink":
            return .smaller
        default:
            return nil
        }
    }
}

/// Appearance changes Steve can make to his own 3D character.
public enum SteveCompanionAppearanceChange: String, CaseIterable, Hashable, Sendable {
    case glassesOn = "glasses_on"
    case glassesOff = "glasses_off"
    case blackShirt = "black_shirt"
    case blueShirt = "blue_shirt"
    case toggleOutfit = "toggle_outfit"

    /// Human-readable confirmation used by the `steve_look` tool.
    public var confirmation: String {
        switch self {
        case .glassesOn: return "Put on the glasses."
        case .glassesOff: return "Took off the glasses."
        case .blackShirt: return "Changed to the black turtleneck."
        case .blueShirt: return "Changed to the blue shirt."
        case .toggleOutfit: return "Changed the outfit."
        }
    }

    /// Parses names like `glasses_off`, `glasses-off`, `blue_shirt`, or
    /// `toggle outfit`.
    public static func parse(_ raw: String) -> SteveCompanionAppearanceChange? {
        let normalized = raw
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch normalized {
        case "glasses on", "glasses", "put on glasses", "wear glasses":
            return .glassesOn
        case "glasses off", "no glasses", "take off glasses", "remove glasses":
            return .glassesOff
        case "black shirt", "black", "black turtleneck", "turtleneck", "turtleneck on":
            return .blackShirt
        case "blue shirt", "blue", "blue crewneck", "crewneck", "turtleneck off":
            return .blueShirt
        case "toggle outfit", "change outfit", "outfit", "change clothes":
            return .toggleOutfit
        default:
            return nil
        }
    }
}
