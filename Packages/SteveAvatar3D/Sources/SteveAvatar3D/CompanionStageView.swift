import SwiftUI
import SteveCore

/// Fixed home stage for the idle companion in the Assistant tab. Steve stands
/// on his hologram dock in one place and does not wander over the chat.
public struct CompanionStageView: View {
    private let controller: AvatarRigController
    private let isAnimated: Bool
    private let interactive: Bool
    private let isNight: Bool
    /// When true, draws a bold white outline around the character for visibility.
    private let highContrast: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor
    public init(
        controller: AvatarRigController,
        isAnimated: Bool = true,
        interactive: Bool = true,
        isNight: Bool = false,
        highContrast: Bool = false
    ) {
        self.controller = controller
        self.isAnimated = isAnimated
        self.interactive = interactive
        self.isNight = isNight
        self.highContrast = highContrast
    }

    public var body: some View {
        let animated = isAnimated && !reduceMotion
        GeometryReader { proxy in
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { timeline in
                    stage(time: timeline.date.timeIntervalSinceReferenceDate, size: proxy.size)
                }
            } else {
                stage(time: 0, size: proxy.size)
            }
        }
    }

    private func stage(time: TimeInterval, size: CGSize) -> some View {
        let config = controller.config
        let pose = controller.pose(at: time)
        let avatarSide = min(size.height * 0.98, min(size.width - 32, 166))
        let aura = max(0.15, config.glowIntensity) * (config.hasAccessory(.halo) ? 1.0 : 0.6) * (isNight ? 1.25 : 1.0)
        return ZStack {
            if isNight {
                RadialGradient(
                    colors: [Color(red: 0.12, green: 0.14, blue: 0.28).opacity(0.85), .clear],
                    center: .center,
                    startRadius: 4,
                    endRadius: avatarSide * 0.8
                )
                .frame(width: avatarSide * 1.6, height: avatarSide * 1.2)
                .blur(radius: 14)
            }
            Circle()
                .fill(
                    RadialGradient(
                        colors: [config.accentColor.color.opacity(0.30 * aura), .clear],
                        center: .center,
                        startRadius: 4,
                        endRadius: avatarSide * 0.52
                    )
                )
                .frame(width: avatarSide * 1.05, height: avatarSide * 1.05)
                .blur(radius: 8)
            AvatarDockView(accent: config.accentColor, isAwake: true, time: time)
                .frame(width: avatarSide * 0.56, height: avatarSide * 0.38)
                .offset(y: avatarSide * 0.40)
                .allowsHitTesting(false)
            SteveCharacterSceneView(
                pose: pose,
                state: controller.state,
                config: config,
                time: time,
                isAnimated: isAnimated,
                command: controller.commandPose(at: time),
                highContrast: highContrast
            )
            .frame(width: avatarSide, height: avatarSide)
            AvatarEffectOverlay(
                pose: pose,
                config: config,
                state: controller.state,
                time: time
            )
            .frame(width: avatarSide, height: avatarSide)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onTapGesture {
            guard interactive else { return }
            controller.triggerHop()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Steve avatar")
        .accessibilityIdentifier("assistant.avatarPreview")
    }
}

/// Sleek hologram projector dock under Steve's feet.
struct AvatarDockView: View {
    let accent: RGBAColor
    let isAwake: Bool
    let time: TimeInterval

    var body: some View {
        let color = accent.color
        let pulse = isAwake ? 0.75 + 0.25 * sin(time * 2.4) : 0.35
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                // Soft glow rising from the dock.
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [color.opacity(0.55 * pulse), .clear],
                            center: .center,
                            startRadius: 2,
                            endRadius: w * 0.55
                        )
                    )
                    .frame(width: w * 1.15, height: h * 0.8)
                    .blur(radius: 7)
                    .offset(y: h * 0.16)

                // Pedestal side.
                RoundedRectangle(cornerRadius: h * 0.14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.13, green: 0.13, blue: 0.17),
                                Color(red: 0.035, green: 0.035, blue: 0.06),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.76, height: h * 0.34)
                    .offset(y: h * 0.26)

                // Glossy top deck.
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.19, green: 0.19, blue: 0.24),
                                Color(red: 0.055, green: 0.055, blue: 0.085),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.82, height: h * 0.36)
                    .overlay(
                        Ellipse()
                            .strokeBorder(color.opacity(isAwake ? 0.88 : 0.42), lineWidth: 1.5)
                    )
                    .overlay(
                        Ellipse()
                            .fill(
                                RadialGradient(
                                    colors: [color.opacity(isAwake ? 0.55 * pulse : 0.14), .clear],
                                    center: .center,
                                    startRadius: 1,
                                    endRadius: w * 0.3
                                )
                            )
                            .frame(width: w * 0.62, height: h * 0.24)
                    )
                    .offset(y: h * 0.14)

                // Status lamp.
                Circle()
                    .fill(isAwake ? color : Color.white.opacity(0.38))
                    .frame(width: 4, height: 4)
                    .shadow(color: isAwake ? color.opacity(0.9) : .clear, radius: 4)
                    .offset(y: h * 0.38)
            }
            .frame(width: w, height: h)
        }
        .accessibilityHidden(true)
    }
}
