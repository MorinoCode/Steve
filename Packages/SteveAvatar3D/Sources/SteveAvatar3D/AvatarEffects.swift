import SwiftUI
import SteveCore

/// Soft glow, sparkles, thought dots, and sound bars around the 3D bust.
/// These replace the old pixel overlays with smooth, modern accents.
struct AvatarEffectOverlay: View {
    let pose: PixelStevePose
    let config: AvatarConfig
    let state: AvatarState
    let time: TimeInterval

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if pose.sparkling || isEmergingOrDismissing {
                    sparkles(side: side)
                }
                if pose.thoughtDots > 0 {
                    thoughtDots(side: side)
                }
                if showsSoundBars {
                    soundBars(side: side)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var isEmergingOrDismissing: Bool {
        state == .emerging || state == .dismissing
    }

    private var speakingAmplitude: Double {
        if case .speaking(let amplitude) = state {
            return Double(min(max(amplitude, 0), 1))
        }
        return 0
    }

    private var showsSoundBars: Bool {
        if case .speaking = state { return true }
        return state == .listening
    }

    private func sparkles(side: CGFloat) -> some View {
        let spots: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
            (-0.34, -0.30, 0.070),
            (0.34, -0.24, 0.056),
            (-0.28, 0.10, 0.044),
            (0.36, 0.16, 0.064),
            (0.04, -0.40, 0.046),
        ]
        return ForEach(Array(spots.enumerated()), id: \.offset) { index, spot in
            let wave = abs(sin(time * 2.6 + Double(index) * 1.3))
            Image(systemName: "sparkle")
                .font(.system(size: side * spot.size, weight: .semibold))
                .foregroundStyle(
                    index.isMultiple(of: 2)
                        ? config.accentColor.color
                        : Color.white.opacity(0.9)
                )
                .opacity(0.35 + 0.65 * wave)
                .scaleEffect(0.8 + 0.35 * wave)
                .position(
                    x: side * (0.5 + spot.x),
                    y: side * (0.5 + spot.y)
                )
        }
    }

    private func thoughtDots(side: CGFloat) -> some View {
        let diameter = max(5, side * 0.032)
        return HStack(spacing: diameter * 0.55) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(index < pose.thoughtDots ? config.accentColor.color : Color.white.opacity(0.16))
                    .frame(width: diameter, height: diameter)
                    .shadow(
                        color: index < pose.thoughtDots ? config.accentColor.color.opacity(0.7) : .clear,
                        radius: diameter * 0.4
                    )
            }
        }
        .padding(.horizontal, diameter * 0.9)
        .padding(.vertical, diameter * 0.7)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.45))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        )
        .position(x: side * 0.82, y: side * 0.20)
    }

    private func soundBars(side: CGFloat) -> some View {
        let barWidth = max(3, side * 0.018)
        let maxHeight = max(12, side * 0.12)
        return HStack(alignment: .bottom, spacing: barWidth * 0.7) {
            ForEach(0..<4, id: \.self) { index in
                let phase = time * (state == .listening ? 5.0 : 8.0) + Double(index) * 1.1
                let level = state == .listening
                    ? 0.35 + 0.35 * abs(sin(phase))
                    : 0.30 + 0.70 * max(0.25, speakingAmplitude) * abs(sin(phase))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [config.accentColor.color, config.accentColor.color.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: barWidth, height: maxHeight * level)
            }
        }
        .padding(.horizontal, barWidth * 1.4)
        .padding(.vertical, barWidth * 1.2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.4))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                )
        )
        .position(x: side * 0.18, y: side * 0.82)
    }
}
