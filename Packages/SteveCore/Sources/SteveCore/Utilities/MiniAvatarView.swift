import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// A compact portrait of the realistic 3D Steve companion used inside widgets,
/// Live Activities, onboarding, and small headers. It mirrors the avatar colors
/// and status with a soft glow and a ring.
public struct MiniAvatarView: View {
    public var primary: RGBAColor
    public var accent: RGBAColor
    public var status: SteveActivityStatus
    public var amplitude: Double
    public var size: CGFloat

    public init(
        primary: RGBAColor = .pixelWhite,
        accent: RGBAColor = .stevePurple,
        status: SteveActivityStatus = .dormant,
        amplitude: Double = 0,
        size: CGFloat = 44
    ) {
        self.primary = primary
        self.accent = accent
        self.status = status
        self.amplitude = min(max(amplitude, 0), 1)
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accent.color.opacity(haloOpacity),
                            Color.black.opacity(0.55),
                        ],
                        center: .center,
                        startRadius: size * 0.06,
                        endRadius: size * 0.62
                    )
                )
                .frame(width: size * 1.22, height: size * 1.22)
                .blur(radius: size * 0.05)

            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.13, green: 0.13, blue: 0.17), Color(red: 0.04, green: 0.04, blue: 0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                portraitView
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                accent.color.opacity(ringOpacity),
                                primary.color.opacity(0.35),
                                Color.white.opacity(0.12),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(1, size * 0.032)
                    )
            )
            .shadow(color: accent.color.opacity(haloOpacity * 0.7), radius: size * 0.08)

            statusBadge
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var portraitView: some View {
        if let url = Bundle.module.url(forResource: "steve-bust-portrait", withExtension: "png"),
           let image = platformPortrait(url: url) {
            image
                .resizable()
                .scaledToFill()
                .frame(width: size * 0.96, height: size * 0.96)
                .scaleEffect(portraitScale)
                .offset(y: -size * 0.015)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(accent.color.opacity(0.7))
                .frame(width: size * 0.62, height: size * 0.62)
        }
    }

    private func platformPortrait(url: URL) -> Image? {
        #if os(iOS)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: image)
        #elseif os(macOS)
        guard let image = NSImage(contentsOf: url) else { return nil }
        return Image(nsImage: image)
        #endif
    }

    private var haloOpacity: Double {
        switch status {
        case .dormant: return 0.12
        case .emerging: return 0.3
        case .listening: return 0.45
        case .thinking: return 0.6
        case .speaking: return 0.5 + 0.35 * amplitude
        case .dismissing: return 0.2
        }
    }

    private var ringOpacity: Double {
        switch status {
        case .dormant, .dismissing: return 0.45
        case .emerging: return 0.7
        case .listening: return 0.95
        case .thinking: return 0.85
        case .speaking: return 0.8 + 0.2 * amplitude
        }
    }

    private var portraitScale: CGFloat {
        if case .speaking = status {
            return 1.0 + 0.025 * amplitude
        }
        return 1.0
    }

    @ViewBuilder
    private var statusBadge: some View {
        if size >= 30 {
            switch status {
            case .listening, .speaking, .thinking:
                ZStack {
                    Circle().fill(Color.black.opacity(0.72))
                    Circle().strokeBorder(accent.color.opacity(0.85), lineWidth: max(1, size * 0.02))
                    badgeGlyph
                }
                .frame(width: max(12, size * 0.28), height: max(12, size * 0.28))
                .offset(x: size * 0.35, y: size * 0.33)
            case .dormant, .emerging, .dismissing:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var badgeGlyph: some View {
        switch status {
        case .listening:
            Circle()
                .fill(Color(red: 0.22, green: 0.82, blue: 0.75))
                .frame(width: max(4, size * 0.085), height: max(4, size * 0.085))
        case .thinking:
            HStack(spacing: max(1, size * 0.018)) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(accent.color)
                        .frame(width: max(2, size * 0.04), height: max(2, size * 0.04))
                }
            }
        case .speaking:
            HStack(alignment: .bottom, spacing: max(1, size * 0.024)) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(accent.color)
                        .frame(
                            width: max(1.5, size * 0.035),
                            height: max(4, size * (index == 1 ? 0.13 : 0.085))
                        )
                }
            }
        case .dormant, .emerging, .dismissing:
            EmptyView()
        }
    }
}
