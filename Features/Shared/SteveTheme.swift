import SwiftUI
import SteveCore

/// Dark pixel-companion visual language: near-black panels, thin gray borders,
/// purple and teal accents, and monospaced labels.
enum SteveTheme {
    static let background = Color(red: 14.0 / 255.0, green: 14.0 / 255.0, blue: 16.0 / 255.0)
    static let panel = Color(red: 21.0 / 255.0, green: 21.0 / 255.0, blue: 24.0 / 255.0)
    static let panelRaised = Color(red: 30.0 / 255.0, green: 30.0 / 255.0, blue: 34.0 / 255.0)
    static let border = Color(red: 42.0 / 255.0, green: 42.0 / 255.0, blue: 45.0 / 255.0)
    static let purple = RGBAColor.stevePurple.color
    static let purpleDeep = RGBAColor.stevePurpleDeep.color
    static let teal = RGBAColor.steveTeal.color
    static let text = Color(red: 244.0 / 255.0, green: 242.0 / 255.0, blue: 236.0 / 255.0)
    static let textDim = Color(red: 160.0 / 255.0, green: 160.0 / 255.0, blue: 168.0 / 255.0)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.30)

    /// High contrast variants for accessibility mode.
    static let highContrastBorder = Color.white
    static let highContrastText = Color.white
    static let highContrastTextDim = Color(red: 200.0 / 255.0, green: 200.0 / 255.0, blue: 200.0 / 255.0)

    /// Returns the appropriate border color based on high contrast mode.
    static func border(highContrast: Bool = false) -> Color {
        highContrast ? highContrastBorder : SteveTheme.border
    }

    /// Returns the appropriate text color based on high contrast mode.
    static func textColor(highContrast: Bool = false) -> Color {
        highContrast ? highContrastText : SteveTheme.text
    }

    /// Returns the appropriate dim text color based on high contrast mode.
    static func textDimColor(highContrast: Bool = false) -> Color {
        highContrast ? highContrastTextDim : SteveTheme.textDim
    }
}

    /// Fixed-size monospaced font for titles. Respects the design's pixel aesthetic.
    static func title(_ size: CGFloat = 20) -> Font {
        .system(size: size, weight: .bold, design: .monospaced)
    }

    /// Fixed-size monospaced font for section headings.
    static func heading(_ size: CGFloat = 15) -> Font {
        .system(size: size, weight: .semibold, design: .monospaced)
    }

    /// Fixed-size monospaced font for labels and small text.
    static func label(_ size: CGFloat = 12) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }
}

extension Color {
    /// Dark app background shared by every main surface.
    static var steveBackground: Color {
        SteveTheme.background
    }
}

/// Subtle retro pixel grid used behind the companion and panels.
struct PixelGridBackground: View {
    var lineColor: Color = SteveTheme.border.opacity(0.55)
    var spacing: CGFloat = 18

    var body: some View {
        Canvas { context, size in
            guard spacing > 0 else { return }
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                x += spacing
            }
            var y: CGFloat = 0
            while y <= size.height {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                y += spacing
            }
            context.stroke(path, with: .color(lineColor), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Small dark chip with a thin pixel border.
struct PixelChip: View {
    var text: String
    var tint: Color = SteveTheme.purple
    var systemImage: String?

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(text)
                .font(SteveTheme.label(12))
                .lineLimit(1)
        }
        .foregroundStyle(SteveTheme.text)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(SteveTheme.panel.opacity(0.92))
        )
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(0.45), lineWidth: 1)
        )
    }
}
