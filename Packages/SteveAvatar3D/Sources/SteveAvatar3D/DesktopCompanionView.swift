import Observation
import SteveCore
import SwiftUI

/// Observable state for the macOS desktop companion window. The AppKit
/// controller updates these values on its animation ticks; SwiftUI renders the
/// full-body 3D character, aura, effects, and entrance/exit transforms from them.
@MainActor
@Observable
public final class DesktopCompanionModel {
    public let rig: AvatarRigController
    public var time: TimeInterval = 0
    public var facingLeft: Bool = false
    public var isWalking: Bool = false
    public var entranceStyle: DesktopEntranceStyle = .pop
    /// `0` = start of the entrance animation, `1` = fully on screen.
    public var entranceProgress: Double = 1
    /// Progress of the leave animation after a click.
    public var exitProgress: Double = 0
    public var isExiting: Bool = false
    /// Drives the SceneKit render loop. False while hidden or in UI tests.
    public var isSceneActive: Bool = true

    public init(config: AvatarConfig = .default) {
        self.rig = AvatarRigController(config: config)
    }
}

/// The desktop Steve on macOS: the full-body 3D character, its aura, and the
/// smooth accessory effects on a transparent background. He stays at one spot
/// and breathes; the AppKit panel intercepts clicks to hide him. The view is
/// also exposed as the `desktop.steve` accessibility element for UI tests.
public struct DesktopCompanionView: View {
    private let model: DesktopCompanionModel

    @MainActor
    public init(model: DesktopCompanionModel) {
        self.model = model
    }

    public var body: some View {
        let config = model.rig.config
        let rawState = model.rig.state
        let state: AvatarState = rawState.isVisible ? rawState : .idle
        let motion = DesktopCompanionMotion.visualTransform(
            style: model.entranceStyle,
            entranceProgress: model.entranceProgress,
            exitProgress: model.isExiting ? model.exitProgress : 0
        )
        let pose = renderedPose()
        let aura = auraStrength(for: config)
        let sceneTime = model.isSceneActive ? model.time : 0

        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if aura > 0.01 {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [config.accentColor.color.opacity(0.34 * aura), .clear],
                                center: .center,
                                startRadius: side * 0.05,
                                endRadius: side * 0.56
                            )
                        )
                        .frame(width: side * 1.08, height: side * 1.08)
                        .blur(radius: 8)
                }
                SteveCharacterSceneView(
                    pose: pose,
                    state: state,
                    config: config,
                    time: sceneTime,
                    isAnimated: model.isSceneActive,
                    facingLeft: model.facingLeft,
                    isWalking: model.isWalking && state == .idle,
                    command: model.rig.commandPose(at: model.time)
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                AvatarEffectOverlay(
                    pose: pose,
                    config: config,
                    state: state,
                    time: sceneTime
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .scaleEffect(motion.scale)
            .rotationEffect(.degrees(motion.rotationDegrees))
            .opacity(motion.opacity)
            .blur(radius: motion.blurRadius)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Steve")
        .accessibilityHint("Click to hide Steve")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("desktop.steve")
    }

    private func renderedPose() -> PixelStevePose {
        var pose = model.rig.pose(
            at: model.time,
            motion: AvatarMotion(isWalking: model.isWalking, facingLeft: model.facingLeft)
        )
        pose.dissolve = 1
        if model.entranceProgress < 1 || model.isExiting {
            pose.sparkling = true
        }
        return pose
    }

    private func auraStrength(for config: AvatarConfig) -> Double {
        if config.hasAccessory(.halo) {
            return max(0.35, config.glowIntensity)
        }
        return config.glowIntensity * 0.55
    }
}
