import Observation
import SteveCore
import SwiftUI

#if os(macOS)
import AppKit

/// NSHostingView subclass that accepts file drops on the desktop companion panel.
final class FileDropHostingView<Content: View>: NSHostingView<Content> {
    var onDropFiles: (([URL]) -> Void)?

    override init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL, .text, .URL])
    }

    @objc required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL, .text, .URL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else {
            return false
        }
        onDropFiles?(urls)
        return true
    }
}

/// Wraps content in a FileDropHostingView so SwiftUI can receive file drops.
struct FileDropHostingViewRepresentable<Content: View>: NSViewRepresentable {
    let content: Content
    let onDropFiles: (([URL]) -> Void)?

    func makeNSView(context: Context) -> FileDropHostingView<Content> {
        let view = FileDropHostingView(rootView: content)
        view.onDropFiles = onDropFiles
        return view
    }

    func updateNSView(_ nsView: FileDropHostingView<Content>, context: Context) {
        nsView.rootView = content
        nsView.onDropFiles = onDropFiles
    }
}
#endif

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
    /// Called when files are dropped onto the companion panel (macOS only).
    public var onDropFiles: (([URL]) -> Void)?

    @MainActor
    public init(model: DesktopCompanionModel, onDropFiles: (([URL]) -> Void)? = nil, highContrast: Bool = false) {
        self.model = model
        self.onDropFiles = onDropFiles
        self.highContrast = highContrast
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

        let companionContent = GeometryReader { proxy in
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
                    command: model.rig.commandPose(at: model.time),
                    mood: model.rig.mood,
                    highContrast: highContrast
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

#if os(macOS)
        if let onDropFiles {
            FileDropHostingViewRepresentable(content: companionContent, onDropFiles: onDropFiles)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Steve")
                .accessibilityHint("Click to hide Steve, or drop files to share them")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("desktop.steve")
        } else {
            companionContent
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Steve")
                .accessibilityHint("Click to hide Steve")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("desktop.steve")
        }
#else
        companionContent
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Steve")
            .accessibilityHint("Click to hide Steve")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("desktop.steve")
#endif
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
