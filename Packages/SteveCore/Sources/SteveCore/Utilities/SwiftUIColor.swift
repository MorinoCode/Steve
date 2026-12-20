import SwiftUI

public extension RGBAColor {
    /// SwiftUI color representation.
    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// Best-effort conversion from a SwiftUI `Color` into RGBA components.
    init(color: Color) {
        #if canImport(UIKit)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
            self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
        } else {
            self.init(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        }
        #elseif canImport(AppKit)
        let resolved = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(white: 0.5, alpha: 1)
        self.init(
            red: Double(resolved.redComponent),
            green: Double(resolved.greenComponent),
            blue: Double(resolved.blueComponent),
            alpha: Double(resolved.alphaComponent)
        )
        #else
        self.init(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        #endif
    }
}
