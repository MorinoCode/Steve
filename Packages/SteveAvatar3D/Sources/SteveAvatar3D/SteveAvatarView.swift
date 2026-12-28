import SwiftUI
import SteveCore

/// Renders the animated realistic 3D Steve companion.
/// Each view is driven by the shared `AvatarRigController` so the main stage,
/// preview cards, and floating panel show the same character and state.
public struct SteveAvatarView: View {
    private let controller: AvatarRigController
    private let isAnimated: Bool
    private let interactive: Bool
    /// When true, draws a bold white outline around the character for visibility.
    private let highContrast: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - isAnimated: Pass `false` in UI tests so the continuous render loop
    ///     does not keep XCUITest waiting for the app to become idle.
    ///   - interactive: When `true`, tapping Steve makes him hop.
    ///   - highContrast: When true, draws a bold outline around the character.
    @MainActor
    public init(controller: AvatarRigController, isAnimated: Bool = true, interactive: Bool = false, highContrast: Bool = false) {
        self.controller = controller
        self.isAnimated = isAnimated
        self.interactive = interactive
        self.highContrast = highContrast
    }

    public var body: some View {
        let animated = isAnimated && !reduceMotion
        Group {
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: isPaused)) { timeline in
                    avatar(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                avatar(time: Date().timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityHidden(true)
    }

    private var isPaused: Bool {
        !controller.state.isVisible && controller.state != .dismissing
    }

    private func avatar(time: TimeInterval) -> some View {
        let config = controller.config
        let pose = controller.pose(at: time)
        let proportions = proportions(for: config.headPreset)
        let sceneTime = isAnimated ? time : 0
        let aura = auraStrength(for: config)

        return GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if aura > 0.01 {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [config.accentColor.color.opacity(0.38 * aura), .clear],
                                center: .center,
                                startRadius: side * 0.05,
                                endRadius: side * 0.56
                            )
                        )
                        .frame(width: side * 1.12, height: side * 1.12)
                        .blur(radius: 6)
                }
                SteveCharacterSceneView(
                    pose: pose,
                    state: controller.state,
                    config: config,
                    time: sceneTime,
                    isAnimated: isAnimated,
                    highContrast: highContrast
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                AvatarEffectOverlay(
                    pose: pose,
                    config: config,
                    state: controller.state,
                    time: sceneTime
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .scaleEffect(
            x: CGFloat(config.scale) * proportions.x,
            y: CGFloat(config.scale) * proportions.y
        )
        .opacity(visibility(for: pose))
        .contentShape(Rectangle())
        .onTapGesture {
            guard interactive else { return }
            controller.triggerHop()
        }
    }

    private func auraStrength(for config: AvatarConfig) -> Double {
        if config.hasAccessory(.halo) {
            return max(0.35, config.glowIntensity)
        }
        return config.glowIntensity * 0.55
    }

    private func visibility(for pose: PixelStevePose) -> Double {
        switch controller.state {
        case .emerging, .dismissing:
            return 0.30 + 0.70 * pose.dissolve
        default:
            return 1.0
        }
    }

    private func proportions(for preset: HeadPreset) -> (x: CGFloat, y: CGFloat) {
        switch preset {
        case .classic: return (1.0, 1.0)
        case .round: return (1.045, 0.97)
        case .tall: return (0.95, 1.05)
        case .orb: return (1.03, 1.0)
        }
    }
}
