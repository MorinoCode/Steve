import Foundation

/// The screen edge that the 3D avatar emerges from and docks to.
public enum AnchorEdge: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case topIslandOrNotch
    case leftEdge
    case rightEdge
    case bottomEdge

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topIslandOrNotch: return "Top (Dynamic Island / Notch)"
        case .leftEdge: return "Left Edge"
        case .rightEdge: return "Right Edge"
        case .bottomEdge: return "Bottom Edge"
        }
    }

    public var shortName: String {
        switch self {
        case .topIslandOrNotch: return "Top"
        case .leftEdge: return "Left"
        case .rightEdge: return "Right"
        case .bottomEdge: return "Bottom"
        }
    }

    public var systemImage: String {
        switch self {
        case .topIslandOrNotch: return "arrow.up.to.line"
        case .leftEdge: return "arrow.left.to.line"
        case .rightEdge: return "arrow.right.to.line"
        case .bottomEdge: return "arrow.down.to.line"
        }
    }
}
