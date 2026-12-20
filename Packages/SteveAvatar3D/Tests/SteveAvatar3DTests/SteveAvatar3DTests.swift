import CoreGraphics
import Foundation
import SwiftUI
import Testing
import SteveCore
@testable import SteveAvatar3D

@Suite("SteveAvatar3D")
@MainActor
struct SteveAvatar3DTests {
    @Test("Rig controller transitions through all states")
    func stateMachine() {
        let controller = AvatarRigController(config: .default)
        #expect(controller.state == .dormant)
        #expect(!controller.state.isVisible)

        let states: [AvatarState] = [
            .idle,
            .emerging,
            .listening,
            .thinking,
            .speaking(amplitude: 0.75),
            .dismissing,
            .dormant,
        ]
        for state in states {
            controller.setState(state)
            #expect(controller.state == state)
            #expect(controller.statusLabel == state.statusLabel)
        }
        #expect(controller.state == .dormant)
        #expect(!controller.state.isVisible)
    }

    @Test("Idle and listening poses animate with stepped pixel motion")
    func idleAndListeningPoses() {
        let controller = AvatarRigController(config: .default)
        controller.setState(.idle, at: 0)

        let first = controller.pose(at: 1.0)
        let later = controller.pose(at: 1.5)
        #expect(first.dissolve == 1)
        #expect([PixelSteveFrame.idleA, .idleB, .earTwitch].contains(first.frame))
        #expect([PixelSteveFrame.idleA, .idleB, .earTwitch].contains(later.frame))
        #expect(first.frame != .perk)
        #expect(!first.showSoundBars)

        controller.setState(.listening, at: 10)
        let listening = controller.pose(at: 10.4)
        #expect(listening.frame == .perk)
        #expect(listening.showSoundBars)
        #expect(listening.dissolve == 1)
    }

    @Test("Thinking shows tilt and thought dots, speaking flaps the mouth")
    func thinkingAndSpeakingPoses() {
        let controller = AvatarRigController(config: .default)
        controller.setState(.thinking, at: 0)
        let thinking = controller.pose(at: 0.5)
        #expect(thinking.frame == .tilt)
        #expect(thinking.headOffsetX == 1)
        #expect(thinking.thoughtDots >= 1 && thinking.thoughtDots <= 3)

        controller.setState(.speaking(amplitude: 0.9), at: 0)
        let frames = Set((0..<20).map { controller.pose(at: Double($0) * 0.06).frame })
        #expect(frames.contains(.speak))
        #expect(frames.contains(.speakSmile))
        #expect(frames.contains(.speakWide))
        let speaking = controller.pose(at: 0.18)
        #expect(speaking.dissolve == 1)
        #expect(speaking.eyes == .happy)

        // Even at zero amplitude the mouth keeps moving while speaking.
        controller.setState(.speaking(amplitude: 0), at: 0)
        let quietFrames = Set((0..<12).map { controller.pose(at: Double($0) * 0.05).frame })
        #expect(quietFrames.contains(.speak))
        #expect(quietFrames.contains(.speakSmile))
    }

    @Test("Walking motion uses alternating walk frames and bounce")
    func walkingPoses() {
        let controller = AvatarRigController(config: .default)
        controller.setState(.idle, at: 0)
        let walking = AvatarMotion(isWalking: true, facingLeft: true)
        let samples = (0..<12).map { controller.pose(at: Double($0) * 0.09, motion: walking) }
        let frames = Set(samples.map(\.frame))
        #expect(frames.contains(.walkA))
        #expect(frames.contains(.walkB))
        #expect(!frames.contains(.idleA))
        #expect(samples.allSatisfy { $0.dissolve == 1 })
        #expect(samples.contains { $0.bobOffset < 0 })

        // Active states keep their own pose even if motion is passed in.
        controller.setState(.speaking(amplitude: 0), at: 5)
        let speaking = controller.pose(at: 5.2, motion: walking)
        #expect(speaking.frame != .walkA && speaking.frame != .walkB)
    }

    @Test("Emerging and dismissing dissolve the sprite, and hops move it up")
    func transitionAndHopPoses() {
        let controller = AvatarRigController(config: .default)
        controller.setState(.emerging, at: 0)
        let start = controller.pose(at: 0)
        let middle = controller.pose(at: 0.16)
        let end = controller.pose(at: 0.4)
        #expect(start.dissolve < middle.dissolve)
        #expect(middle.dissolve < end.dissolve)
        #expect(end.dissolve == 1)
        #expect(end.sparkling)

        controller.setState(.dismissing, at: 1)
        let dismissStart = controller.pose(at: 1)
        let dismissEnd = controller.pose(at: 1.3)
        #expect(dismissStart.dissolve > dismissEnd.dissolve)
        #expect(dismissEnd.dissolve == 0)

        controller.setState(.idle, at: 2)
        controller.triggerHop(at: 2.1)
        let hop = controller.pose(at: 2.2)
        #expect(hop.bobOffset < 0)
        #expect(hop.sparkling)
    }

    @Test("Dormant pose draws no layers; idle pose draws the pixel cat")
    func layerVisibility() {
        let controller = AvatarRigController(config: .default)
        controller.setState(.dormant, at: 0)
        let hidden = PixelSteveArt.layers(for: controller.pose(at: 0.1), style: PixelSteveStyle(config: controller.config))
        #expect(hidden.isEmpty)

        controller.setState(.idle, at: 1)
        let style = PixelSteveStyle(config: controller.config)
        let layers = PixelSteveArt.layers(for: controller.pose(at: 1.1), style: style)
        #expect(!layers.isEmpty)
        let cellCount = layers.reduce(0) { $0 + $1.cells.count }
        #expect(cellCount > 100)
        let colors = Set(layers.map(\.color))
        #expect(colors.contains(RGBAColor.pixelWhite))
        #expect(colors.contains(RGBAColor.stevePurple))
    }

    @Test("Every sprite frame has the expected grid size")
    func frameGridIntegrity() {
        for frame in PixelSteveFrame.allCases {
            let rows = PixelSteveArt.rows(for: frame)
            #expect(rows.count == PixelSteveArt.rows)
            for row in rows {
                #expect(row.count == PixelSteveArt.columns)
            }
        }
        #expect(PixelSteveArt.glintCells.count == 6)
    }

    @Test("Accessories and materials change the rendered layers")
    func accessoriesAndStyle() {
        var config = AvatarConfig.default
        let controller = AvatarRigController(config: config)
        controller.setState(.idle, at: 0)
        let pose = controller.pose(at: 0.1)

        #expect(controller.areGlassesEnabled)
        #expect(controller.isTeeEnabled)
        #expect(controller.isHaloEnabled)

        config.setAccessory(.roundGlasses, enabled: false)
        config.setAccessory(.turtleneck, enabled: false)
        config.setAccessory(.halo, enabled: false)
        config.glowIntensity = 0
        controller.updateConfig(config)
        #expect(!controller.areGlassesEnabled)
        #expect(!controller.isTeeEnabled)
        #expect(!controller.isHaloEnabled)

        let plainStyle = PixelSteveStyle(config: config)
        let plainLayers = PixelSteveArt.layers(for: pose, style: plainStyle)
        let plainCells = plainLayers.flatMap(\.cells)
        // No tee sheen layer when the black tee is off.
        #expect(!plainLayers.contains { $0.color == RGBAColor(red: 0.13, green: 0.13, blue: 0.15) })
        // Eyes are drawn when the shades are off.
        #expect(!plainCells.isEmpty)

        config.setAccessory(.roundGlasses, enabled: true)
        config.setAccessory(.halo, enabled: true)
        config.material = .metallic
        config.primaryColor = .silver
        controller.updateConfig(config)
        let glowStyle = PixelSteveStyle(config: config)
        let glowLayers = PixelSteveArt.layers(for: pose, style: glowStyle)
        #expect(controller.areGlassesEnabled)
        #expect(controller.isHaloEnabled)
        #expect(glowLayers.count != plainLayers.count)
        #expect(glowLayers.contains { $0.color == RGBAColor.silver })
    }

    @Test("Each view gets independent layout while sharing controller poses")
    func independentLayouts() {
        let controller = AvatarRigController(config: .default)
        controller.setState(.listening, at: 0)
        let pose = controller.pose(at: 0.2)

        let small = PixelSteveLayout(size: CGSize(width: 64, height: 64))
        let large = PixelSteveLayout(size: CGSize(width: 240, height: 240))
        #expect(small.scale >= 1)
        #expect(large.scale > small.scale)
        #expect(PixelSteveLayout(size: CGSize(width: 10, height: 10)).scale > 0)

        let smallLayers = PixelSteveArt.layers(for: pose, style: PixelSteveStyle(config: .default))
        let largeLayers = PixelSteveArt.layers(for: pose, style: PixelSteveStyle(config: .default))
        #expect(smallLayers.count == largeLayers.count)
        #expect(smallLayers.flatMap(\.cells).count == largeLayers.flatMap(\.cells).count)

        var config = AvatarConfig.default
        config.primaryColor = .mint
        controller.updateConfig(config)
        let updated = PixelSteveArt.layers(for: controller.pose(at: 0.2), style: PixelSteveStyle(config: controller.config))
        #expect(updated.contains { $0.color == RGBAColor.mint })
    }

    @Test("Pixar character look maps glasses, turtleneck, and material settings")
    func characterLook() {
        let defaults = AvatarConfig.default
        #expect(SteveCharacterLook.usesGlasses(defaults))
        #expect(SteveCharacterLook.usesTurtleneck(defaults))

        let turtleneck = SteveCharacterLook.sweaterColor(turtleneck: true)
        let crew = SteveCharacterLook.sweaterColor(turtleneck: false)
        #expect(turtleneck != crew)
        #expect(turtleneck.red < 0.1 && turtleneck.green < 0.1 && turtleneck.blue < 0.12)
        #expect(crew.blue > crew.red)

        var config = AvatarConfig.default
        config.material = .metallic
        #expect(SteveCharacterLook.surfaceRoughness(for: config) < SteveCharacterLook.surfaceRoughness(for: defaults))
    }

    @Test("Character scene shows glasses and turtleneck from config")
    func characterSceneAccessories() {
        let controller = SteveCharacterSceneController()
        let pose = PixelStevePose(frame: .idleA, dissolve: 1, sparklePhase: 0)
        var config = AvatarConfig.default
        controller.update(pose: pose, state: .idle, config: config, time: 0, facingLeft: false, isWalking: false)
        #expect(controller.isLoaded)
        #expect(!controller.glassesNode.isHidden)
        #expect(!controller.collarNode.isHidden)
        #expect(controller.crewCollarNode.isHidden)

        config.setAccessory(.roundGlasses, enabled: false)
        config.setAccessory(.turtleneck, enabled: false)
        controller.update(pose: pose, state: .speaking(amplitude: 0.5), config: config, time: 1, facingLeft: false, isWalking: false)
        #expect(controller.glassesNode.isHidden)
        #expect(controller.collarNode.isHidden)
        #expect(!controller.crewCollarNode.isHidden)
    }

    @Test("Anchor transition maps edges to alignments and insets")
    func anchorTransitionHelpers() {
        let metrics = AdaptiveLayoutMetrics(
            horizontalCompact: true,
            isMac: false,
            topInset: 47,
            bottomInset: 34,
            canvasSize: CGSize(width: 390, height: 844)
        )
        #expect(AnchorTransitionView<EmptyView>.alignment(for: .topIslandOrNotch) == .top)
        #expect(AnchorTransitionView<EmptyView>.alignment(for: .leftEdge) == .leading)
        #expect(AnchorTransitionView<EmptyView>.alignment(for: .rightEdge) == .trailing)
        #expect(AnchorTransitionView<EmptyView>.alignment(for: .bottomEdge) == .bottom)

        let topInsets = AnchorTransitionView<EmptyView>.insets(for: .topIslandOrNotch, metrics: metrics)
        #expect(topInsets.top > 47)
        let bottomInsets = AnchorTransitionView<EmptyView>.insets(for: .bottomEdge, metrics: metrics)
        #expect(bottomInsets.bottom > 34)

        for edge in AnchorEdge.allCases {
            let transition = AnchorTransitionView<EmptyView>.transition(for: edge)
            _ = transition
        }
    }

    @Test("Desktop character stays on screen and clamps back when a display is removed")
    func desktopClampStaysOnScreen() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 1440, y: 0, width: 1920, height: 1080),
        ]
        let panelSize = CGSize(width: 250, height: 310)
        let onScreen = CGPoint(x: 500, y: 400)
        #expect(DesktopCompanionMotion.clampToScreens(center: onScreen, screens: screens, panelSize: panelSize) == onScreen)

        // A point on a removed display moves into the nearest usable screen area.
        let moved = DesktopCompanionMotion.clampToScreens(
            center: CGPoint(x: 2500, y: 400),
            screens: [screens[0]],
            panelSize: panelSize
        )
        let remaining = DesktopCompanionMotion.usableCenterBounds(for: screens[0], panelSize: panelSize)
        #expect(remaining.insetBy(dx: -0.5, dy: -0.5).contains(moved))

        // A point past the desktop edge comes back inside the right screen.
        let union = screens.reduce(screens[0]) { $0.union($1) }
        let edge = DesktopCompanionMotion.clampToScreens(
            center: CGPoint(x: union.maxX + 500, y: 500),
            screens: screens,
            panelSize: panelSize
        )
        let right = DesktopCompanionMotion.usableCenterBounds(for: screens[1], panelSize: panelSize)
        #expect(right.insetBy(dx: -0.5, dy: -0.5).contains(edge))
    }

    @Test("Command animations run once, sit holds, and stand clears")
    func commandAnimations() {
        let controller = AvatarRigController(config: .default)
        controller.setState(.idle, at: 0)
        #expect(controller.commandPose(at: 0) == nil)

        controller.triggerCommand(.jump, at: 10)
        #expect(controller.commandPose(at: 10.1)?.action == .jump)
        #expect((controller.commandPose(at: 10.3)?.progress ?? 0) > 0.2)
        #expect(controller.commandPose(at: 11.0) == nil)

        controller.triggerCommand(.sit, at: 20)
        #expect(controller.commandPose(at: 25) == AvatarCommandPose(action: .sit, progress: 1))
        controller.triggerCommand(.stand, at: 26)
        #expect(controller.commandPose(at: 26) == nil)

        controller.triggerCommand(.dance, at: 30)
        #expect(controller.commandPose(at: 31)?.action == .dance)
        #expect(controller.commandPose(at: 33.0) == nil)

        controller.triggerCommand(.sit, at: 40)
        controller.setState(.dormant, at: 41)
        #expect(controller.commandPose(at: 41) == nil)
    }

    @Test("Go to the window targets the window's bottom-right area inside the screen")
    func nearWindowTarget() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 250, height: 310)
        let window = CGRect(x: 100, y: 100, width: 800, height: 500)
        let target = DesktopCompanionMotion.nearWindowCenter(windowFrame: window, screenFrame: screen, panelSize: panelSize)
        #expect(target.x == window.maxX - panelSize.width / 2 - 12)
        #expect(target.y == window.minY + panelSize.height / 2 + 12)
        let tiny = CGRect(x: -500, y: -500, width: 20, height: 20)
        let clamped = DesktopCompanionMotion.nearWindowCenter(windowFrame: tiny, screenFrame: screen, panelSize: panelSize)
        let bounds = DesktopCompanionMotion.usableCenterBounds(for: screen, panelSize: panelSize)
        #expect(clamped == CGPoint(x: bounds.minX, y: bounds.minY))
    }

    @Test("Desktop corner targets sit at usable corners and movement eases")
    func desktopCornerTargets() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 250, height: 310)
        let bounds = DesktopCompanionMotion.usableCenterBounds(for: screen, panelSize: panelSize)
        #expect(DesktopCompanionMotion.position(for: .topLeft, in: screen, panelSize: panelSize) == CGPoint(x: bounds.minX, y: bounds.maxY))
        #expect(DesktopCompanionMotion.position(for: .topRight, in: screen, panelSize: panelSize) == CGPoint(x: bounds.maxX, y: bounds.maxY))
        #expect(DesktopCompanionMotion.position(for: .bottomLeft, in: screen, panelSize: panelSize) == CGPoint(x: bounds.minX, y: bounds.minY))
        #expect(DesktopCompanionMotion.position(for: .bottomRight, in: screen, panelSize: panelSize) == CGPoint(x: bounds.maxX, y: bounds.minY))
        #expect(DesktopCompanionMotion.position(for: .center, in: screen, panelSize: panelSize) == CGPoint(x: bounds.midX, y: bounds.midY))

        let from = CGPoint(x: 300, y: 300)
        let to = CGPoint(x: 900, y: 700)
        #expect(DesktopCompanionMotion.movePosition(from: from, to: to, progress: 0) == from)
        #expect(DesktopCompanionMotion.movePosition(from: from, to: to, progress: 1) == to)
        let mid = DesktopCompanionMotion.movePosition(from: from, to: to, progress: 0.5)
        #expect(abs(mid.x - 600) < 0.001 && abs(mid.y - 500) < 0.001)
        #expect(DesktopCompanionMotion.moveDuration > 0.2)
    }

    @Test("Desktop entrances pick every style without immediate repeats")
    func desktopEntranceStyleSelection() {
        var random = DesktopRandom(seed: 99)
        var previous: DesktopEntranceStyle?
        var seen: Set<DesktopEntranceStyle> = []
        for _ in 0..<40 {
            let style = DesktopCompanionMotion.nextEntranceStyle(using: &random, avoiding: previous)
            #expect(style != previous)
            seen.insert(style)
            previous = style
        }
        #expect(seen == Set(DesktopEntranceStyle.allCases))

        var repeatableA = DesktopRandom(seed: 5)
        var repeatableB = DesktopRandom(seed: 5)
        let sequenceA = (0..<8).map { _ in DesktopCompanionMotion.nextEntranceStyle(using: &repeatableA) }
        let sequenceB = (0..<8).map { _ in DesktopCompanionMotion.nextEntranceStyle(using: &repeatableB) }
        #expect(sequenceA == sequenceB)
    }

    @Test("Desktop entrance plans start off-screen or at the target and settle to identity")
    func desktopEntrancePlans() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 224, height: 224)
        let destination = CGPoint(x: 700, y: 420)
        var random = DesktopRandom(seed: 11)
        for style in DesktopEntranceStyle.allCases {
            let plan = DesktopCompanionMotion.makeEntrancePlan(
                style: style,
                destination: destination,
                screenFrame: screen,
                panelSize: panelSize,
                using: &random
            )
            #expect(plan.style == style)
            #expect(plan.destination == destination)
            #expect(plan.duration > 0)
            #expect(DesktopCompanionMotion.entrancePosition(for: plan, progress: 0) == plan.start)
            #expect(DesktopCompanionMotion.entrancePosition(for: plan, progress: 1) == destination)
            if style == .glide || style == .drop {
                #expect(!screen.contains(plan.start))
            } else {
                #expect(plan.start == destination)
            }

            let startVisual = DesktopCompanionMotion.visualTransform(
                style: style,
                entranceProgress: 0,
                exitProgress: 0
            )
            let endVisual = DesktopCompanionMotion.visualTransform(
                style: style,
                entranceProgress: 1,
                exitProgress: 0
            )
            #expect(startVisual.opacity == 0)
            #expect(startVisual.scale != 1 || startVisual.rotationDegrees != 0 || startVisual.blurRadius != 0)
            #expect(abs(endVisual.scale - 1) < 0.0001)
            #expect(abs(endVisual.rotationDegrees) < 0.0001)
            #expect(abs(endVisual.opacity - 1) < 0.0001)
            #expect(abs(endVisual.blurRadius) < 0.0001)
            let middle = DesktopCompanionMotion.visualTransform(
                style: style,
                entranceProgress: 0.5,
                exitProgress: 0
            )
            #expect(middle.opacity > 0 && middle.opacity <= 1)
        }
    }

    @Test("Desktop exit plan leaves every screen through the nearest outer edge")
    func desktopExitPlans() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 1440, y: 0, width: 1920, height: 1080),
        ]
        let union = screens.reduce(screens[0]) { $0.union($1) }
        let panelSize = CGSize(width: 224, height: 224)
        let leftCenter = CGPoint(x: 150, y: 450)
        guard let leftPlan = DesktopCompanionMotion.makeExitPlan(
            from: leftCenter,
            screens: screens,
            panelSize: panelSize
        ) else {
            Issue.record("Missing left exit plan")
            return
        }
        #expect(leftPlan.from == leftCenter)
        #expect(leftPlan.to.x < union.minX - panelSize.width / 2)
        #expect(leftPlan.duration == DesktopCompanionMotion.exitDuration)
        #expect(DesktopCompanionMotion.exitPosition(for: leftPlan, progress: 0) == leftCenter)
        #expect(DesktopCompanionMotion.exitPosition(for: leftPlan, progress: 1) == leftPlan.to)
        let leftTargetRect = CGRect(
            x: leftPlan.to.x - panelSize.width / 2,
            y: leftPlan.to.y - panelSize.height / 2,
            width: panelSize.width,
            height: panelSize.height
        )
        #expect(!union.intersects(leftTargetRect))
        let exitVisual = DesktopCompanionMotion.visualTransform(
            style: .pop,
            entranceProgress: 1,
            exitProgress: 1
        )
        #expect(exitVisual.opacity == 0)

        guard let rightPlan = DesktopCompanionMotion.makeExitPlan(
            from: CGPoint(x: 3160, y: 500),
            screens: screens,
            panelSize: panelSize
        ) else {
            Issue.record("Missing right exit plan")
            return
        }
        #expect(rightPlan.to.x > union.maxX + panelSize.width / 2)
    }

    @Test("Desktop random spots cover all screens inside usable bounds")
    func desktopRandomSpots() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: 1440, y: 0, width: 1920, height: 1080),
        ]
        let panelSize = CGSize(width: 224, height: 224)
        var random = DesktopRandom(seed: 2026)
        var hits: Set<Int> = []
        for _ in 0..<200 {
            guard let spot = DesktopCompanionMotion.randomSpot(
                screens: screens,
                panelSize: panelSize,
                using: &random
            ) else {
                Issue.record("Missing random spot")
                return
            }
            hits.insert(spot.screenIndex)
            let bounds = DesktopCompanionMotion.usableCenterBounds(
                for: spot.screenFrame,
                panelSize: panelSize
            )
            #expect(bounds.insetBy(dx: -0.5, dy: -0.5).contains(spot.point))
        }
        #expect(hits == Set([0, 1]))
    }
}
