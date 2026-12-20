import Foundation

/// Places where the macOS desktop companion can be asked to sit.
public enum SteveCompanionPosition: String, CaseIterable, Hashable, Sendable {
    case topLeft = "top_left"
    case topRight = "top_right"
    case bottomLeft = "bottom_left"
    case bottomRight = "bottom_right"
    case center

    /// Human-readable name used in spoken confirmations.
    public var displayName: String {
        switch self {
        case .topLeft: return "top left corner"
        case .topRight: return "top right corner"
        case .bottomLeft: return "bottom left corner"
        case .bottomRight: return "bottom right corner"
        case .center: return "center of the screen"
        }
    }

    /// Parses names like `top_right`, `top-right`, `top right corner`,
    /// `upper left`, `bottom left`, `middle`, or `center`.
    public static func parse(_ raw: String) -> SteveCompanionPosition? {
        let normalized = raw
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch normalized {
        case "top left", "top left corner", "top left side", "upper left", "upper left corner":
            return .topLeft
        case "top right", "top right corner", "top right side", "upper right", "upper right corner", "top corner":
            return .topRight
        case "bottom left", "bottom left corner", "bottom left side", "lower left", "lower left corner":
            return .bottomLeft
        case "bottom right", "bottom right corner", "bottom right side", "lower right", "lower right corner", "bottom corner", "corner":
            return .bottomRight
        case "center", "centre", "middle", "center of the screen", "middle of the screen":
            return .center
        default:
            return nil
        }
    }
}
