import Foundation

/// A platform-independent RGBA color value used for persistence and cross-package transport.
public struct RGBAColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    /// Parses `#RRGGBB` or `#RRGGBBAA` strings.
    public init?(hex: String) {
        var string = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if string.hasPrefix("#") { string.removeFirst() }
        guard string.count == 6 || string.count == 8, let value = UInt64(string, radix: 16) else {
            return nil
        }
        if string.count == 6 {
            self.init(
                red: Double((value >> 16) & 0xFF) / 255.0,
                green: Double((value >> 8) & 0xFF) / 255.0,
                blue: Double(value & 0xFF) / 255.0
            )
        } else {
            self.init(
                red: Double((value >> 24) & 0xFF) / 255.0,
                green: Double((value >> 16) & 0xFF) / 255.0,
                blue: Double((value >> 8) & 0xFF) / 255.0,
                alpha: Double(value & 0xFF) / 255.0
            )
        }
    }

    public var hexString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    // MARK: - Palette

    public static let graphite = RGBAColor(red: 0.16, green: 0.17, blue: 0.20)
    public static let silver = RGBAColor(red: 0.82, green: 0.84, blue: 0.87)
    public static let keynoteBlue = RGBAColor(red: 0.15, green: 0.45, blue: 0.95)
    public static let haloWhite = RGBAColor(red: 0.95, green: 0.97, blue: 1.0)
    public static let warmAmber = RGBAColor(red: 1.0, green: 0.72, blue: 0.30)
    public static let midnight = RGBAColor(red: 0.06, green: 0.07, blue: 0.10)
    public static let skin = RGBAColor(red: 0.93, green: 0.78, blue: 0.66)
    public static let cobalt = RGBAColor(red: 0.12, green: 0.30, blue: 0.85)
    public static let mint = RGBAColor(red: 0.30, green: 0.85, blue: 0.68)

    // MARK: Pixel companion palette

    public static let pixelWhite = RGBAColor(red: 244.0 / 255.0, green: 242.0 / 255.0, blue: 236.0 / 255.0)
    public static let pixelInk = RGBAColor(red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 14.0 / 255.0)
    public static let pixelPanel = RGBAColor(red: 21.0 / 255.0, green: 21.0 / 255.0, blue: 24.0 / 255.0)
    public static let pixelBorder = RGBAColor(red: 42.0 / 255.0, green: 42.0 / 255.0, blue: 45.0 / 255.0)
    public static let stevePurple = RGBAColor(red: 178.0 / 255.0, green: 72.0 / 255.0, blue: 240.0 / 255.0)
    public static let stevePurpleDeep = RGBAColor(red: 122.0 / 255.0, green: 52.0 / 255.0, blue: 184.0 / 255.0)
    public static let steveTeal = RGBAColor(red: 57.0 / 255.0, green: 208.0 / 255.0, blue: 190.0 / 255.0)
}
