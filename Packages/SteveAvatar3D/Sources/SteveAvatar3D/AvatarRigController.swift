import Foundation
import Observation
import SteveCore

/// Extra motion layered on top of the state pose (for example while the cat
/// walks across the screen in its roaming mode).
public struct AvatarMotion: Equatable, Sendable {
    public var isWalking: Bool
    public var facingLeft: Bool

    public init(isWalking: Bool = false, facingLeft: Bool = false) {
        self.isWalking = isWalking
        self.facingLeft = facingLeft
    }

    public static let still = AvatarMotion()
}

/// A temporary command animation layered on top of the state pose.
public struct AvatarCommandPose: Equatable, Sendable {
    public var action: SteveCompanionAction
    public var progress: Double

    public init(action: SteveCompanionAction, progress: Double) {
        self.action = action
        self.progress = min(max(progress, 0), 1)
    }
}

/// Owns the pixel-Steve state machine, configuration, and step animation.
/// Each `SteveAvatarView` asks the controller for a pose at its timeline tick,
/// so multiple windows and the floating panel stay in sync.
@MainActor
@Observable
public final class AvatarRigController {
    public private(set) var state: AvatarState = .dormant
    public private(set) var config: AvatarConfig
    private var stateChangedAt: TimeInterval = 0
    private var hopStart: TimeInterval?
    @ObservationIgnored private var commandAction: SteveCompanionAction?
    @ObservationIgnored private var commandStartedAt: TimeInterval = 0
    /// Steve's current mood, which shapes avatar expressions (brow, eyes, head tilt).
    public private(set) var mood: Mood = .neutral

    public init(config: AvatarConfig = .default) {
        self.config = config
    }

    public var statusLabel: String { state.statusLabel }

    public var isHaloEnabled: Bool {
        config.hasAccessory(.halo) || config.glowIntensity > 0.05
    }

    public var areGlassesEnabled: Bool {
        config.hasAccessory(.roundGlasses)
    }

    public var isTeeEnabled: Bool {
        config.hasAccessory(.turtleneck)
    }

    /// Transitions the avatar state machine.
    public func setState(_ newState: AvatarState) {
        setState(newState, at: Date().timeIntervalSinceReferenceDate)
    }

    /// Transitions at an explicit time. Used by tests and deterministic previews.
    public func setState(_ newState: AvatarState, at time: TimeInterval) {
        guard newState != state else { return }
        state = newState
        stateChangedAt = time
        if !newState.isVisible {
            hopStart = nil
            clearCommand()
        }
    }

    /// Starts a command animation (`jump`, `spin`, `dance`, or `sit`).
    /// `stand` clears a held sit pose.
    public func triggerCommand(_ action: SteveCompanionAction) {
        triggerCommand(action, at: Date().timeIntervalSinceReferenceDate)
    }

    /// Starts a command animation at an explicit time. Used by tests.
    public func triggerCommand(_ action: SteveCompanionAction, at time: TimeInterval) {
        switch action {
        case .jump, .spin, .dance, .sit:
            commandAction = action
            commandStartedAt = time
        case .stand:
            clearCommand()
        default:
            break
        }
    }

    /// Stops any running or held command animation.
    public func clearCommand() {
        commandAction = nil
        commandStartedAt = 0
    }

    /// Sets Steve's mood, which shapes avatar expressions (brow, eyes, head tilt).
    public func setMood(_ mood: Mood) {
        guard self.mood != mood else { return }
        self.mood = mood
    }

    /// Returns the active command animation and its progress, or `nil` when
    /// none is active. One-shot actions end by themselves; `sit` stays until
    /// Steve is told to stand or he hides.
    public func commandPose(at time: TimeInterval) -> AvatarCommandPose? {
        guard let action = commandAction else { return nil }
        let elapsed = max(0, time - commandStartedAt)
        switch action {
        case .sit:
            return AvatarCommandPose(action: action, progress: 1)
        case .jump, .spin, .dance:
            let duration: TimeInterval
            switch action {
            case .jump: duration = 0.75
            case .spin: duration = 0.95
            default: duration = 2.6
            }
            guard elapsed < duration else {
                commandAction = nil
                return nil
            }
            return AvatarCommandPose(action: action, progress: min(max(elapsed / duration, 0), 1))
        default:
            commandAction = nil
            return nil
        }
    }

    /// Updates the shared configuration; every view reads it on its next tick.
    public func updateConfig(_ newConfig: AvatarConfig) {
        config = newConfig
    }

    /// Triggers a short pixel hop with a sparkle burst.
    public func triggerHop() {
        triggerHop(at: Date().timeIntervalSinceReferenceDate)
    }

    /// Triggers a hop at an explicit time. Used by tests.
    public func triggerHop(at time: TimeInterval) {
        hopStart = time
    }

    /// Returns the stepped animation frame for a given timeline time.
    public func pose(at time: TimeInterval) -> PixelStevePose {
        pose(at: time, motion: .still)
    }

    /// Returns the stepped animation frame for a given timeline time and extra
    /// motion (walking cycles used while the companion roams the screen).
    public func pose(at time: TimeInterval, motion: AvatarMotion) -> PixelStevePose {
        let elapsed = max(0, time - stateChangedAt)
        let energy = min(max(config.animationEnergy, 0), 1)
        let cadence = 0.65 + energy * 0.8
        let phase = Int(time * 3) % 4

        var hopOffset = 0
        var sparkleBurst = false
        if let hopStart {
            let hop = time - hopStart
            if hop >= 0 && hop < 0.45 {
                let hops = [-1, -2, -2, -1, 0]
                let index = min(hops.count - 1, Int(hop / (0.45 / Double(hops.count))))
                hopOffset = hops[index]
                sparkleBurst = true
            }
        }

        switch state {
        case .dormant:
            return PixelStevePose(frame: .idleA, dissolve: 0, sparklePhase: phase)

        case .idle:
            if motion.isWalking {
                // Stepped waddle: alternating paw frames with a one-pixel bounce.
                let stepInterval = 0.17 - energy * 0.05
                let step = Int(time / stepInterval)
                let frame: PixelSteveFrame = step % 2 == 0 ? .walkA : .walkB
                let bounce = hopOffset == 0 ? (step % 2 == 0 ? 0 : -1) : hopOffset
                let glint = Int(time * (1.2 + energy * 1.1)) % 3 == 1 ? 1 : 0
                return PixelStevePose(
                    frame: frame,
                    bobOffset: bounce,
                    dissolve: 1,
                    glintPhase: glint,
                    eyes: eyeStyle(at: time),
                    sparkling: sparkleBurst,
                    sparklePhase: phase
                )
            }
            let step = Int(time * cadence / 0.42)
            let bob = (step % 4 == 1 || step % 4 == 2) ? -1 : 0
            let twitch = time.truncatingRemainder(dividingBy: 4.2)
            if twitch < 0.16 && elapsed > 0.35 {
                return PixelStevePose(
                    frame: .earTwitch,
                    dissolve: 1,
                    eyes: eyeStyle(at: time),
                    sparklePhase: phase
                )
            }
            let frame: PixelSteveFrame = Int(time * cadence / 0.55) % 2 == 0 ? .idleA : .idleB
            let glint = Int(time * cadence / 1.9) % 3 == 1 ? 1 : 0
            return PixelStevePose(
                frame: frame,
                bobOffset: hopOffset == 0 ? bob : hopOffset,
                dissolve: 1,
                glintPhase: glint,
                eyes: eyeStyle(at: time),
                sparkling: sparkleBurst,
                sparklePhase: phase
            )

        case .emerging:
            let progress = min(1, elapsed / 0.32)
            let dissolve = progress * progress * (3 - 2 * progress)
            return PixelStevePose(
                frame: .idleA,
                bobOffset: hopOffset,
                dissolve: dissolve,
                sparkling: true,
                sparklePhase: phase
            )

        case .listening:
            let bob = Int(time * cadence / 0.28) % 2 == 0 ? 0 : -1
            return PixelStevePose(
                frame: .perk,
                bobOffset: hopOffset == 0 ? bob : hopOffset,
                dissolve: 1,
                glintPhase: Int(time * 2) % 2,
                sparkling: sparkleBurst,
                showSoundBars: true,
                soundBarPhase: Int(time * 7) % 3,
                sparklePhase: phase
            )

        case .thinking:
            let dots = 1 + Int(elapsed * 2.6) % 3
            let bob = Int(time * cadence / 0.5) % 2 == 0 ? 0 : -1
            return PixelStevePose(
                frame: .tilt,
                headOffsetX: 1,
                bobOffset: hopOffset == 0 ? bob : hopOffset,
                dissolve: 1,
                glintPhase: Int(time * 5) % 2,
                eyes: .happy,
                sparkling: sparkleBurst,
                thoughtDots: dots,
                sparklePhase: phase
            )

        case .speaking(let amplitude):
            let level = min(max(amplitude, 0), 1)
            // The mouth always moves while speaking, even if amplitude is low.
            // Higher amplitude opens wider and alternates faster between shapes.
            let step = Int(time * 11) % 4
            let frame: PixelSteveFrame
            switch level {
            case 0.5...:
                frame = [.speakSmile, .speak, .speakWide, .speak][step]
            case 0.15..<0.5:
                frame = [.speakSmile, .speak, .speakSmile, .speak][step]
            default:
                frame = [.speakSmile, .speak, .speakSmile, .speakSmile][step]
            }
            let fast = level > 0.45
            let bob = (fast ? Int(time * 11) % 2 == 0 : Int(time * cadence / 0.3) % 2 == 0) ? -1 : 0
            return PixelStevePose(
                frame: frame,
                bobOffset: hopOffset == 0 ? bob : hopOffset,
                dissolve: 1,
                glintPhase: Int(time * 3) % 2,
                eyes: .happy,
                sparkling: sparkleBurst || level > 0.65,
                sparklePhase: phase
            )

        case .dismissing:
            let progress = min(1, elapsed / 0.26)
            return PixelStevePose(
                frame: .idleA,
                bobOffset: hopOffset,
                dissolve: max(0, 1 - progress),
                sparkling: true,
                sparklePhase: phase
            )
        }
    }

    private func eyeStyle(at time: TimeInterval) -> PixelSteveEyeStyle {
        let cycle = time.truncatingRemainder(dividingBy: 3.4)
        if cycle < 0.12 { return .blink }
        return .open
    }
}
