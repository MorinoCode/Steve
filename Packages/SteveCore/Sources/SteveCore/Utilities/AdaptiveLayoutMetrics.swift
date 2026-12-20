import Foundation
import CoreGraphics

/// Layout inputs derived from size classes, safe areas, and the available canvas.
/// Used to adapt the overlay for compact iPhone, unfolded/foldable iPhone,
/// iPad Split View, and macOS windows.
public struct AdaptiveLayoutMetrics: Sendable, Equatable {
    public var horizontalCompact: Bool
    public var verticalCompact: Bool
    public var isMac: Bool
    public var topInset: Double
    public var bottomInset: Double
    public var leadingInset: Double
    public var trailingInset: Double
    public var canvasSize: CGSize

    public init(
        horizontalCompact: Bool = false,
        verticalCompact: Bool = false,
        isMac: Bool = false,
        topInset: Double = 0,
        bottomInset: Double = 0,
        leadingInset: Double = 0,
        trailingInset: Double = 0,
        canvasSize: CGSize = CGSize(width: 390, height: 844)
    ) {
        self.horizontalCompact = horizontalCompact
        self.verticalCompact = verticalCompact
        self.isMac = isMac
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.leadingInset = leadingInset
        self.trailingInset = trailingInset
        self.canvasSize = canvasSize
    }

    /// True for unfolded iPhones, iPads, and wide Mac windows.
    public var isWideCanvas: Bool {
        if canvasSize.width >= 700 { return true }
        if !isMac && !horizontalCompact { return true }
        return false
    }

    /// True on a compact iPhone in portrait.
    public var isCompactPhone: Bool {
        !isMac && horizontalCompact && !isWideCanvas
    }

    /// A good on-screen diameter for the avatar stage.
    public var avatarDiameter: Double {
        let base: Double = isMac ? 240 : (isWideCanvas ? 300 : 220)
        if verticalCompact {
            return base * 0.82
        }
        return base
    }

    public var overlayPadding: Double {
        isWideCanvas ? 28 : 16
    }

    public var transcriptMaxWidth: Double {
        isWideCanvas ? 560 : max(220, Double(min(canvasSize.width, 420)) - overlayPadding * 2)
    }

    /// Size of the floating macOS panel used before the compact HUD split.
    public var floatingPanelSize: CGSize {
        CGSize(width: avatarDiameter + 120, height: avatarDiameter + 210)
    }

    /// Size of the compact macOS HUD panel (status, microphone, and quick input).
    /// The 3D character lives separately in its own desktop companion window.
    public var floatingHUDSize: CGSize {
        CGSize(width: avatarDiameter + 120, height: 144)
    }

    public var topAnchorInset: Double {
        topInset + overlayPadding
    }

    public var bottomAnchorInset: Double {
        bottomInset + overlayPadding
    }

    public static let `default` = AdaptiveLayoutMetrics()
}
