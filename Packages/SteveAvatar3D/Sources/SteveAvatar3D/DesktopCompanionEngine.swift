import CoreGraphics
import Foundation
import SteveCore

/// Random number generator for the desktop companion planner. Seeded
/// generators produce repeatable plans for tests; production uses a random seed.
public struct DesktopRandom: Sendable {
    private var state: UInt64

    public init(seed: UInt64? = nil) {
        self.state = seed ?? UInt64.random(in: UInt64.min...UInt64.max)
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func unit() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    public mutating func double(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    public mutating func int(upperBound: Int) -> Int {
        guard upperBound > 0 else { return 0 }
        return Int(nextUInt64() % UInt64(upperBound))
    }
}

/// How Steve enters the screen when he is called.
public enum DesktopEntranceStyle: String, CaseIterable, Hashable, Sendable {
    /// Slides in from a random screen edge.
    case glide
    /// Drops from above the screen and bounces to a stop.
    case drop
    /// Pops open with an overshoot and a small spin at the destination.
    case pop
    /// Zooms and unblurs into place with a spin.
    case warp
}

/// Window-centre path for one entrance animation.
public struct DesktopEntrancePlan: Equatable, Sendable {
    public var style: DesktopEntranceStyle
    public var start: CGPoint
    public var destination: CGPoint
    public var duration: TimeInterval

    public init(style: DesktopEntranceStyle, start: CGPoint, destination: CGPoint, duration: TimeInterval) {
        self.style = style
        self.start = start
        self.destination = destination
        self.duration = duration
    }
}

/// Window-centre path used when Steve leaves the screen after a click.
public struct DesktopExitPlan: Equatable, Sendable {
    public var from: CGPoint
    public var to: CGPoint
    public var duration: TimeInterval

    public init(from: CGPoint, to: CGPoint, duration: TimeInterval) {
        self.from = from
        self.to = to
        self.duration = duration
    }
}

/// A point chosen for a new appearance, together with the screen it belongs to.
public struct DesktopEntranceSpot: Equatable, Sendable {
    public var screenIndex: Int
    public var screenFrame: CGRect
    public var point: CGPoint

    public init(screenIndex: Int, screenFrame: CGRect, point: CGPoint) {
        self.screenIndex = screenIndex
        self.screenFrame = screenFrame
        self.point = point
    }
}

/// Visual transform applied to the companion while it appears or leaves.
public struct DesktopCompanionVisual: Equatable, Sendable {
    public var scale: Double
    public var rotationDegrees: Double
    public var opacity: Double
    public var blurRadius: Double

    public init(scale: Double, rotationDegrees: Double, opacity: Double, blurRadius: Double) {
        self.scale = scale
        self.rotationDegrees = rotationDegrees
        self.opacity = opacity
        self.blurRadius = blurRadius
    }
}

/// Pure geometry, random plans, and easing shared by the macOS desktop companion.
/// Steve appears at one spot, stays there, and leaves when clicked.
public enum DesktopCompanionMotion {
    public static let exitDuration: TimeInterval = 0.42
    public static let moveDuration: TimeInterval = 0.75
    public static let screenMargin: CGFloat = 8

    /// Target avatar centre for a requested corner or the center of a screen.
    /// Uses Cocoa coordinates (origin bottom-left), inside the usable area.
    public static func position(
        for position: SteveCompanionPosition,
        in screenFrame: CGRect,
        panelSize: CGSize,
        margin: CGFloat = screenMargin
    ) -> CGPoint {
        let bounds = usableCenterBounds(for: screenFrame, panelSize: panelSize, margin: margin)
        switch position {
        case .topLeft:
            return CGPoint(x: bounds.minX, y: bounds.maxY)
        case .topRight:
            return CGPoint(x: bounds.maxX, y: bounds.maxY)
        case .bottomLeft:
            return CGPoint(x: bounds.minX, y: bounds.minY)
        case .bottomRight:
            return CGPoint(x: bounds.maxX, y: bounds.minY)
        case .center:
            return CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    /// Eased path for a requested move from one avatar centre to another.
    public static func movePosition(from: CGPoint, to: CGPoint, progress: Double) -> CGPoint {
        lerp(from, to, CGFloat(easeInOutCubic(progress)))
    }

    /// Target avatar centre for “go to the window”: the bottom-right area of
    /// the front window, clamped inside the usable screen area. Both frames use
    /// Cocoa coordinates (origin bottom-left).
    public static func nearWindowCenter(
        windowFrame: CGRect,
        screenFrame: CGRect,
        panelSize: CGSize,
        margin: CGFloat = screenMargin
    ) -> CGPoint {
        let bounds = usableCenterBounds(for: screenFrame, panelSize: panelSize, margin: margin)
        let inset: CGFloat = 12
        let x = windowFrame.maxX - panelSize.width / 2 - inset
        let y = windowFrame.minY + panelSize.height / 2 + inset
        return CGPoint(
            x: min(max(x, bounds.minX), bounds.maxX),
            y: min(max(y, bounds.minY), bounds.maxY)
        )
    }

    /// Area where the avatar centre can be placed so the whole panel stays on
    /// the screen, with a small margin.
    public static func usableCenterBounds(
        for screenFrame: CGRect,
        panelSize: CGSize,
        margin: CGFloat = screenMargin
    ) -> CGRect {
        guard screenFrame.width > 0, screenFrame.height > 0 else { return .zero }
        let halfWidth = panelSize.width / 2 + margin
        let halfHeight = panelSize.height / 2 + margin
        let insetX = min(halfWidth, max(0, (screenFrame.width - 2) / 2))
        let insetY = min(halfHeight, max(0, (screenFrame.height - 2) / 2))
        return screenFrame.insetBy(dx: insetX, dy: insetY)
    }

    public static func centerBounds(
        for screens: [CGRect],
        panelSize: CGSize,
        margin: CGFloat = screenMargin
    ) -> [CGRect] {
        screens.map { usableCenterBounds(for: $0, panelSize: panelSize, margin: margin) }
    }

    /// Picks a screen weighted by usable area and a random point inside it.
    public static func randomSpot(
        screens: [CGRect],
        panelSize: CGSize,
        margin: CGFloat = screenMargin,
        using random: inout DesktopRandom
    ) -> DesktopEntranceSpot? {
        guard !screens.isEmpty else { return nil }
        let usable = centerBounds(for: screens, panelSize: panelSize, margin: margin)
        let weights = usable.map { max(0, Double($0.width * $0.height)) }
        let total = weights.reduce(0, +)
        let chosenIndex: Int
        if total > 0 {
            var pick = random.unit() * total
            var index = screens.count - 1
            for (candidate, weight) in weights.enumerated() {
                pick -= weight
                if pick <= 0 {
                    index = candidate
                    break
                }
            }
            chosenIndex = index
        } else {
            chosenIndex = random.int(upperBound: screens.count)
        }
        let bounds = usable[chosenIndex]
        let x = bounds.width > 0.001
            ? bounds.minX + bounds.width * CGFloat(random.unit())
            : bounds.midX
        let y = bounds.height > 0.001
            ? bounds.minY + bounds.height * CGFloat(random.unit())
            : bounds.midY
        return DesktopEntranceSpot(
            screenIndex: chosenIndex,
            screenFrame: screens[chosenIndex],
            point: CGPoint(x: x, y: y)
        )
    }

    /// Picks a random entrance style, never the same as the previous call.
    public static func nextEntranceStyle(
        using random: inout DesktopRandom,
        avoiding previous: DesktopEntranceStyle? = nil
    ) -> DesktopEntranceStyle {
        let filtered = DesktopEntranceStyle.allCases.filter { $0 != previous }
        let pool = filtered.isEmpty ? DesktopEntranceStyle.allCases : filtered
        return pool[random.int(upperBound: pool.count)]
    }

    public static func makeEntrancePlan(
        style: DesktopEntranceStyle,
        destination: CGPoint,
        screenFrame: CGRect,
        panelSize: CGSize,
        using random: inout DesktopRandom
    ) -> DesktopEntrancePlan {
        let halfWidth = panelSize.width / 2
        let halfHeight = panelSize.height / 2
        let start: CGPoint
        let duration: TimeInterval
        switch style {
        case .glide:
            let edge = random.int(upperBound: 4)
            let gap: CGFloat = 28
            switch edge {
            case 0:
                start = CGPoint(x: screenFrame.minX - halfWidth - gap, y: destination.y)
            case 1:
                start = CGPoint(x: screenFrame.maxX + halfWidth + gap, y: destination.y)
            case 2:
                start = CGPoint(x: destination.x, y: screenFrame.minY - halfHeight - gap)
            default:
                start = CGPoint(x: destination.x, y: screenFrame.maxY + halfHeight + gap)
            }
            duration = 0.82
        case .drop:
            start = CGPoint(x: destination.x, y: screenFrame.maxY + halfHeight + 30)
            duration = 0.95
        case .pop:
            start = destination
            duration = 0.66
        case .warp:
            start = destination
            duration = 0.72
        }
        return DesktopEntrancePlan(style: style, start: start, destination: destination, duration: duration)
    }

    /// Builds a path from the current position to a point fully outside every
    /// connected screen, through the nearest outer edge.
    public static func makeExitPlan(
        from center: CGPoint,
        screens: [CGRect],
        panelSize: CGSize
    ) -> DesktopExitPlan? {
        guard let first = screens.first else { return nil }
        let union = screens.dropFirst().reduce(first) { $0.union($1) }
        let halfWidth = panelSize.width / 2
        let halfHeight = panelSize.height / 2
        let clearance: CGFloat = 28
        let candidates = [
            CGPoint(x: union.minX - halfWidth - clearance, y: center.y),
            CGPoint(x: union.maxX + halfWidth + clearance, y: center.y),
            CGPoint(x: center.x, y: union.minY - halfHeight - clearance),
            CGPoint(x: center.x, y: union.maxY + halfHeight + clearance),
        ]
        guard let target = candidates.min(by: { distance($0, center) < distance($1, center) }) else {
            return nil
        }
        return DesktopExitPlan(from: center, to: target, duration: exitDuration)
    }

    /// Keeps an existing avatar centre on screen after displays change or a
    /// display is removed. A point already on a usable screen is unchanged.
    public static func clampToScreens(
        center: CGPoint,
        screens: [CGRect],
        panelSize: CGSize,
        margin: CGFloat = screenMargin
    ) -> CGPoint {
        let bounds = centerBounds(for: screens, panelSize: panelSize, margin: margin)
        guard !bounds.isEmpty else { return center }
        if bounds.contains(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(center) }) {
            return center
        }
        var best = center
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for rect in bounds {
            let candidate = CGPoint(
                x: min(max(center.x, rect.minX), rect.maxX),
                y: min(max(center.y, rect.minY), rect.maxY)
            )
            let gap = hypot(candidate.x - center.x, candidate.y - center.y)
            if gap < bestDistance {
                bestDistance = gap
                best = candidate
            }
        }
        return best
    }

    public static func entrancePosition(for plan: DesktopEntrancePlan, progress: Double) -> CGPoint {
        let p = clamp(progress)
        switch plan.style {
        case .glide:
            return lerp(plan.start, plan.destination, CGFloat(easeOutCubic(p)))
        case .drop:
            return lerp(plan.start, plan.destination, CGFloat(easeOutBounce(p)))
        case .pop, .warp:
            return plan.destination
        }
    }

    public static func exitPosition(for plan: DesktopExitPlan, progress: Double) -> CGPoint {
        lerp(plan.from, plan.to, CGFloat(easeInCubic(clamp(progress))))
    }

    public static func visualTransform(
        style: DesktopEntranceStyle,
        entranceProgress: Double,
        exitProgress: Double
    ) -> DesktopCompanionVisual {
        if exitProgress > 0 {
            let e = clamp(exitProgress)
            let eased = easeInCubic(e)
            let scale = 1 - 0.20 * eased
            let opacity = max(0, 1 - pow(e, 1.7))
            let rotation = style == .warp ? -18 * eased : 0
            return DesktopCompanionVisual(
                scale: scale,
                rotationDegrees: rotation,
                opacity: opacity,
                blurRadius: 4 * eased
            )
        }
        let p = clamp(entranceProgress)
        let eased = easeOutCubic(p)
        switch style {
        case .glide:
            return DesktopCompanionVisual(
                scale: 0.86 + 0.14 * eased,
                rotationDegrees: 0,
                opacity: min(1, p * 3.5),
                blurRadius: 0
            )
        case .drop:
            return DesktopCompanionVisual(
                scale: 0.92 + 0.08 * eased,
                rotationDegrees: 0,
                opacity: min(1, p * 4),
                blurRadius: 0
            )
        case .pop:
            let back = easeOutBack(p)
            return DesktopCompanionVisual(
                scale: 0.15 + 0.85 * back,
                rotationDegrees: -16 * (1 - eased),
                opacity: min(1, p * 2.4),
                blurRadius: 0
            )
        case .warp:
            return DesktopCompanionVisual(
                scale: 1.75 - 0.75 * eased,
                rotationDegrees: 24 * (1 - eased),
                opacity: min(1, p * 1.8),
                blurRadius: 9 * (1 - eased)
            )
        }
    }

    public static func easeOutCubic(_ t: Double) -> Double {
        let x = clamp(t)
        let inverse = 1 - x
        return 1 - inverse * inverse * inverse
    }

    public static func easeInCubic(_ t: Double) -> Double {
        let x = clamp(t)
        return x * x * x
    }

    public static func easeInOutCubic(_ t: Double) -> Double {
        let x = clamp(t)
        if x < 0.5 {
            return 4 * x * x * x
        }
        let inverse = -2 * x + 2
        return 1 - inverse * inverse * inverse / 2
    }

    public static func easeOutBack(_ t: Double) -> Double {
        let x = clamp(t)
        let c1 = 1.70158
        let c3 = c1 + 1
        let shifted = x - 1
        return 1 + c3 * shifted * shifted * shifted + c1 * shifted * shifted
    }

    public static func easeOutBounce(_ t: Double) -> Double {
        var x = clamp(t)
        let n1 = 7.5625
        let d1 = 2.75
        if x < 1 / d1 {
            return n1 * x * x
        } else if x < 2 / d1 {
            x -= 1.5 / d1
            return n1 * x * x + 0.75
        } else if x < 2.5 / d1 {
            x -= 2.25 / d1
            return n1 * x * x + 0.9375
        } else {
            x -= 2.625 / d1
            return n1 * x * x + 0.984375
        }
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    private static func lerp(_ from: CGPoint, _ to: CGPoint, _ progress: CGFloat) -> CGPoint {
        CGPoint(
            x: from.x + (to.x - from.x) * progress,
            y: from.y + (to.y - from.y) * progress
        )
    }

    private static func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}
