import CoreGraphics
import SwiftUI

/// Named frames of Steve's pixel-cat companion.
public enum PixelSteveFrame: String, CaseIterable, Sendable {
    case idleA
    case idleB
    case earTwitch
    case perk
    case tilt
    case speak
    case speakSmile
    case speakWide
    case walkA
    case walkB
}

/// Eye expression used when the pixel shades accessory is turned off.
public enum PixelSteveEyeStyle: String, Sendable, Equatable {
    case open
    case blink
    case happy
}

/// One frame of pixel animation plus its stepped offsets and overlays.
public struct PixelStevePose: Equatable, Sendable {
    public var frame: PixelSteveFrame
    /// Horizontal grid offset for overlays that move with the head (shades, eyes).
    public var headOffsetX: Int
    /// Whole-sprite vertical grid offset. Negative values move the cat up.
    public var bobOffset: Int
    /// `0` hides the sprite, `1` shows every pixel. In-between values dissolve pixels in or out.
    public var dissolve: Double
    /// Lens glint shift (`0` or `1` grid pixel).
    public var glintPhase: Int
    public var eyes: PixelSteveEyeStyle
    public var sparkling: Bool
    /// Number of thought dots (`0...3`) drawn above the head.
    public var thoughtDots: Int
    public var showSoundBars: Bool
    public var soundBarPhase: Int
    public var sparklePhase: Int

    public init(
        frame: PixelSteveFrame = .idleA,
        headOffsetX: Int = 0,
        bobOffset: Int = 0,
        dissolve: Double = 1,
        glintPhase: Int = 0,
        eyes: PixelSteveEyeStyle = .open,
        sparkling: Bool = false,
        thoughtDots: Int = 0,
        showSoundBars: Bool = false,
        soundBarPhase: Int = 0,
        sparklePhase: Int = 0
    ) {
        self.frame = frame
        self.headOffsetX = headOffsetX
        self.bobOffset = bobOffset
        self.dissolve = min(max(dissolve, 0), 1)
        self.glintPhase = glintPhase == 0 ? 0 : 1
        self.eyes = eyes
        self.sparkling = sparkling
        self.thoughtDots = min(max(thoughtDots, 0), 3)
        self.showSoundBars = showSoundBars
        self.soundBarPhase = ((soundBarPhase % 3) + 3) % 3
        self.sparklePhase = ((sparklePhase % 4) + 4) % 4
    }

    /// Static icon pose used in widgets, Live Activities, and onboarding headers.
    public static func icon(for status: SteveActivityStatus, amplitude: Double = 0) -> PixelStevePose {
        switch status {
        case .dormant, .dismissing:
            return PixelStevePose(frame: .idleA)
        case .emerging:
            return PixelStevePose(frame: .idleA, sparkling: true)
        case .listening:
            return PixelStevePose(frame: .perk)
        case .thinking:
            return PixelStevePose(frame: .tilt, headOffsetX: 1, thoughtDots: 2)
        case .speaking:
            let clamped = min(max(amplitude, 0), 1)
            return PixelStevePose(frame: clamped > 0.65 ? .speak : .speakSmile, eyes: .happy)
        }
    }
}

/// Colors and accessories used to draw one pixel Steve sprite.
public struct PixelSteveStyle: Equatable, Sendable {
    public var primary: RGBAColor
    public var accent: RGBAColor
    public var material: MaterialPreset
    public var showsGlasses: Bool
    public var showsTee: Bool
    public var showsHalo: Bool
    public var glowIntensity: Double

    public init(
        primary: RGBAColor = .pixelWhite,
        accent: RGBAColor = .stevePurple,
        material: MaterialPreset = .glossy,
        showsGlasses: Bool = true,
        showsTee: Bool = true,
        showsHalo: Bool = false,
        glowIntensity: Double = 0.45
    ) {
        self.primary = primary
        self.accent = accent
        self.material = material
        self.showsGlasses = showsGlasses
        self.showsTee = showsTee
        self.showsHalo = showsHalo
        self.glowIntensity = min(max(glowIntensity, 0), 1)
    }

    public init(config: AvatarConfig) {
        self.init(
            primary: config.primaryColor,
            accent: config.accentColor,
            material: config.material,
            showsGlasses: config.hasAccessory(.roundGlasses),
            showsTee: config.hasAccessory(.turtleneck),
            showsHalo: config.hasAccessory(.halo),
            glowIntensity: config.glowIntensity
        )
    }

    /// True when the aura or halo should draw ambient pixels around the cat.
    public var showsAura: Bool {
        showsHalo || glowIntensity > 0.05
    }
}

/// One block on the virtual pixel canvas.
public struct PixelCell: Hashable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int = 1, height: Int = 1) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// A single-color group of pixels drawn on top of earlier layers.
public struct PixelSteveLayer: Sendable {
    public var color: RGBAColor
    public var cells: [PixelCell]

    public init(color: RGBAColor, cells: [PixelCell]) {
        self.color = color
        self.cells = cells
    }
}

/// Maps the virtual pixel canvas into a view size with crisp integer pixel steps.
public struct PixelSteveLayout: Sendable, Equatable {
    public let scale: CGFloat
    public let originX: CGFloat
    public let originY: CGFloat

    public init(size: CGSize) {
        let fit = min(
            size.width / CGFloat(PixelSteveArt.virtualColumns),
            size.height / CGFloat(PixelSteveArt.virtualRows)
        )
        let resolved: CGFloat
        if fit >= 1 {
            resolved = floor(fit)
        } else {
            resolved = max(fit, 0.01)
        }
        self.scale = resolved
        self.originX = (size.width - CGFloat(PixelSteveArt.virtualColumns) * resolved) / 2
        self.originY = (size.height - CGFloat(PixelSteveArt.virtualRows) * resolved) / 2
    }

    public func rect(for cell: PixelCell) -> CGRect {
        CGRect(
            x: originX + CGFloat(cell.x) * scale,
            y: originY + CGFloat(cell.y) * scale,
            width: CGFloat(cell.width) * scale,
            height: CGFloat(cell.height) * scale
        )
    }
}

/// Draws every pixel cell of one layer in a single filled path.
struct PixelCellsShape: Shape {
    var cells: [PixelCell]
    var layout: PixelSteveLayout

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for cell in cells {
            path.addRect(layout.rect(for: cell))
        }
        return path
    }
}

/// Sprite frames and layers for the original Steve pixel cat.
///
/// Grid tokens: `W` fur, `S` fur shade, `P` accent, `Q` deep accent, `K` ink,
/// `D` tee sheen, `L` glint. The cat art is an original design for Steve.
public enum PixelSteveArt {
    public static let columns = 28
    public static let rows = 32
    public static let virtualColumns = 32
    public static let virtualRows = 42
    public static let spriteOriginX = 2
    public static let spriteOriginY = 4

    public static func rows(for frame: PixelSteveFrame) -> [String] {
        switch frame {
        case .idleA: return idleA
        case .idleB: return idleB
        case .earTwitch: return earTwitch
        case .perk: return perk
        case .tilt: return tilt
        case .speak: return speak
        case .speakSmile: return speakSmile
        case .speakWide: return speakWide
        case .walkA: return walkA
        case .walkB: return walkB
        }
    }

    public static let glintCells: [(x: Int, y: Int)] = [
        (7, 10), (8, 10), (7, 11),
        (16, 10), (17, 10), (16, 11),
    ]

    private static let idleA: [String] = [
        "......KK............KK......",
        ".....KWWK..........KWWK.....",
        "....KWPPWK........KWPPWK....",
        "....KWPPPWK......KWPPPWK....",
        "...KWWPPPWWK....KWWPPPWWK...",
        "...KWWWWWWWK....KWWWWWWWK...",
        "...KWWWWWKKKKKKKKKKWWWWWK...",
        "....KKKKKWWWWWWWWWWKKKKK....",
        ".....KKWWWWWWWWWWWWWWKK.....",
        ".....KWWWWWWWWWWWWWWWWK.....",
        "....KWWWWWWWWWWWWWWWWWWK....",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KWWWWWWWWWWWWWWWWWWWWK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWKKWWWWWWSWKK...",
        "....KWWWWWWWKPPKWWWWWSWK....",
        ".....KWWWWWWWWWWWWWWSWK.....",
        ".....KKWWWWWWWWWWWWSSKKKK...",
        ".......KKWWWWWWWWSSKK.KWWK..",
        ".........KKKKKKKKKK...KWWWK.",
        ".....KKKKKKKKKKKKKKKKKKKKWWK",
        "....KWWWWWWQQQQQQWWWWWWK.KWK",
        "....KWWWWWWWWPPWWWWWWWWK.KWK",
        "...KWWWWWWWWWWWWWWWWWWSWKWWK",
        "...KWWWWWWWWWWWWWWWWWWSWWWK.",
        "...KWWWWWWWWWWWWWWWWWWSWWK..",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWSSWK...",
        "....KSSSWWWWKKKKWWWWSSSK....",
        ".....KKWWWWWKKKKWWWWWKK.....",
        "......KWSWWWKKKKSWWWWK......",
    ]

    private static let idleB: [String] = [
        "......KK............KK......",
        ".....KWWK..........KWWK.....",
        "....KWPPWK........KWPPWK....",
        "....KWPPPWK......KWPPPWK....",
        "...KWWPPPWWK....KWWPPPWWK...",
        "...KWWWWWWWK....KWWWWWWWK...",
        "...KWWWWWKKKKKKKKKKWWWWWK...",
        "....KKKKKWWWWWWWWWWKKKKK....",
        ".....KKWWWWWWWWWWWWWWKK.....",
        ".....KWWWWWWWWWWWWWWWWK.....",
        "....KWWWWWWWWWWWWWWWWWWK....",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KWWWWWWWWWWWWWWWWWWWWK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWKKWWWWWWSWKK...",
        "....KWWWWWWWKPPKWWWWWSWK....",
        ".....KWWWWWWWWWWWWWWSWKK....",
        ".....KKWWWWWWWWWWWWSSKKWK...",
        ".......KKWWWWWWWWSSKKKWWWK..",
        ".........KKKKKKKKKK...KKWWK.",
        ".....KKKKKKKKKKKKKKKKKK.KWK.",
        "....KWWWWWWQQQQQQWWWWWWKKWK.",
        "....KWWWWWWWWPPWWWWWWWWKWWK.",
        "...KWWWWWWWWWWWWWWWWWWSWWK..",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWSSWK...",
        "....KSSSWWWWKKKKWWWWSSSK....",
        ".....KKWWWWWKKKKWWWWWKK.....",
        "......KWSWWWKKKKSWWWWK......",
    ]

    private static let earTwitch: [String] = [        "............................",
        ".....KK..............KK.....",
        "....KWWKKK........KKKWWK....",
        "...KWPPPPWK......KWPPPPWK...",
        "...KWWPPPWWK....KWWPPPWWK...",
        "...KWWWWWWWK....KWWWWWWWK...",
        "...KWWWWWKKKKKKKKKKWWWWWK...",
        "....KKKKKWWWWWWWWWWKKKKK....",
        ".....KKWWWWWWWWWWWWWWKK.....",
        ".....KWWWWWWWWWWWWWWWWK.....",
        "....KWWWWWWWWWWWWWWWWWWK....",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KWWWWWWWWWWWWWWWWWWWWK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWKKWWWWWWSWKK...",
        "....KWWWWWWWKPPKWWWWWSWK....",
        ".....KWWWWWWWWWWWWWWSWK.....",
        ".....KKWWWWWWWWWWWWSSKKKK...",
        ".......KKWWWWWWWWSSKK.KWWK..",
        ".........KKKKKKKKKK...KWWWK.",
        ".....KKKKKKKKKKKKKKKKKKKKWWK",
        "....KWWWWWWQQQQQQWWWWWWK.KWK",
        "....KWWWWWWWWPPWWWWWWWWK.KWK",
        "...KWWWWWWWWWWWWWWWWWWSWKWWK",
        "...KWWWWWWWWWWWWWWWWWWSWWWK.",
        "...KWWWWWWWWWWWWWWWWWWSWWK..",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWSSWK...",
        "....KSSSWWWWKKKKWWWWSSSK....",
        ".....KKWWWWWKKKKWWWWWKK.....",
        "......KWSWWWKKKKSWWWWK......",
    ]

    private static let perk: [String] = [
        ".....KWWK..........KWWK.....",
        "....KWPPWK........KWPPWK....",
        "....KWPPPWK......KWPPPWK....",
        "...KWWPPPPWK....KWPPPPWWK...",
        "...KWWWWWWWK....KWWWWWWWK...",
        "...KWWWWWWWWK..KWWWWWWWWK...",
        "....KKKKKKKKKKKKKKKKKKKK....",
        ".......KKWWWWWWWWWWKK.......",
        ".....KKWWWWWWWWWWWWWWKK.....",
        ".....KWWWWWWWWWWWWWWWWK.....",
        "....KWWWWWWWWWWWWWWWWWWK....",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KWWWWWWWWWWWWWWWWWWWWK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWKKWWWWWWSWKK...",
        "....KWWWWWWWKPPKWWWWWSWK....",
        ".....KWWWWWWWWWWWWWWSWKK....",
        ".....KKWWWWWWWWWWWWSSKKWK...",
        ".......KKWWWWWWWWSSKKKWWWK..",
        ".........KKKKKKKKKK...KKWWK.",
        ".....KKKKKKKKKKKKKKKKKK.KWK.",
        "....KWWWWWWQQQQQQWWWWWWKKWK.",
        "....KWWWWWWWWPPWWWWWWWWKWWK.",
        "...KWWWWWWWWWWWWWWWWWWSWWK..",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWSSWK...",
        "....KSSSWWWWKKKKWWWWSSSK....",
        ".....KKWWWWWKKKKWWWWWKK.....",
        "......KWSWWWKKKKSWWWWK......",
    ]

    private static let tilt: [String] = [
        ".......KK............KK.....",
        "......KWWK..........KWWK....",
        ".....KWPPWK........KWPPWK...",
        ".....KWPPPWK......KWPPPWK...",
        "....KWWPPPWWK....KWWPPPWWK..",
        "....KWWWWWWWK....KWWWWWWWK..",
        "....KWWWWWKKKKKKKKKKWWWWWK..",
        ".....KKKKKWWWWWWWWWWKKKKK...",
        "......KKWWWWWWWWWWWWWWKK....",
        "......KWWWWWWWWWWWWWWWWK....",
        ".....KWWWWWWWWWWWWWWWWWWK...",
        "....KKWWWWWWWWWWWWWWWWWWKK..",
        "....KKWWWWWWWWWWWWWWWWWWKK..",
        "....KWWWWWWWWWWWWWWWWWWWWK..",
        "....KKWWWWWWWWWWWWWWWWWWKK..",
        "....KKWWWWWWWWKKWWWWWWSWKK..",
        ".....KWWWWWWWKPPKWWWWWSWK...",
        "......KWWWWWWWWWWWWWWSWK....",
        "......KKWWWWWWWWWWWWSWKKK...",
        "........KKWWWWWWWWSSKKKWWK..",
        "..........KKKKKKKKKK..KWWWK.",
        ".....KKKKKKKKKKKKKKKKKKKKWWK",
        "....KWWWWWWQQQQQQWWWWWWK.KWK",
        "....KWWWWWWWWPPWWWWWWWWK.KWK",
        "...KWWWWWWWWWWWWWWWWWWSWKWWK",
        "...KWWWWWWWWWWWWWWWWWWSWWWK.",
        "...KWWWWWWWWWWWWWWWWWWSWWK..",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWSSWK...",
        "....KSSSWWWWKKKKWWWWSSSK....",
        ".....KKWWWWWKKKKWWWWWKK.....",
        "......KWSWWWKKKKSWWWWK......",
    ]

    private static let speak: [String] = [
        "......KK............KK......",
        ".....KWWK..........KWWK.....",
        "....KWPPWK........KWPPWK....",
        "....KWPPPWK......KWPPPWK....",
        "...KWWPPPWWK....KWWPPPWWK...",
        "...KWWWWWWWK....KWWWWWWWK...",
        "...KWWWWWKKKKKKKKKKWWWWWK...",
        "....KKKKKWWWWWWWWWWKKKKK....",
        ".....KKWWWWWWWWWWWWWWKK.....",
        ".....KWWWWWWWWWWWWWWWWK.....",
        "....KWWWWWWWWWWWWWWWWWWK....",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KWWWWWWWWWWWWWWWWWWWWK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWKKWWWWWWSWKK...",
        "....KWWWWWWWKKKKWWWWWSWK....",
        ".....KWWWWWWKPPKWWWWSWK.....",
        ".....KKWWWWWWWWWWWWSSKKKK...",
        ".......KKWWWWWWWWSSKK.KWWK..",
        ".........KKKKKKKKKK...KWWWK.",
        ".....KKKKKKKKKKKKKKKKKKKKWWK",
        "....KWWWWWWQQQQQQWWWWWWK.KWK",
        "....KWWWWWWWWPPWWWWWWWWK.KWK",
        "...KWWWWWWWWWWWWWWWWWWSWKWWK",
        "...KWWWWWWWWWWWWWWWWWWSWWWK.",
        "...KWWWWWWWWWWWWWWWWWWSWWK..",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWSSWK...",
        "....KSSSWWWWKKKKWWWWSSSK....",
        ".....KKWWWWWKKKKWWWWWKK.....",
        "......KWSWWWKKKKSWWWWK......",
    ]

    private static let speakSmile: [String] = [
        "......KK............KK......",
        ".....KWWK..........KWWK.....",
        "....KWPPWK........KWPPWK....",
        "....KWPPPWK......KWPPPWK....",
        "...KWWPPPWWK....KWWPPPWWK...",
        "...KWWWWWWWK....KWWWWWWWK...",
        "...KWWWWWKKKKKKKKKKWWWWWK...",
        "....KKKKKWWWWWWWWWWKKKKK....",
        ".....KKWWWWWWWWWWWWWWKK.....",
        ".....KWWWWWWWWWWWWWWWWK.....",
        "....KWWWWWWWWWWWWWWWWWWK....",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KWWWWWWWWWWWWWWWWWWWWK...",
        "...KKWWWWWWWWWWWWWWWWWWKK...",
        "...KKWWWWWWKWKKWKWWWWSWKK...",
        "....KWWWWWWWKPPKWWWWWSWK....",
        ".....KWWWWWWWWWWWWWWSWKK....",
        ".....KKWWWWWWWWWWWWSSKKWK...",
        ".......KKWWWWWWWWSSKKKWWWK..",
        ".........KKKKKKKKKK...KKWWK.",
        ".....KKKKKKKKKKKKKKKKKK.KWK.",
        "....KWWWWWWQQQQQQWWWWWWKKWK.",
        "....KWWWWWWWWPPWWWWWWWWKWWK.",
        "...KWWWWWWWWWWWWWWWWWWSWWK..",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWWSWK...",
        "...KWWWWWWWWWWWWWWWWWSSWK...",
        "....KSSSWWWWKKKKWWWWSSSK....",
        ".....KKWWWWWKKKKWWWWWKK.....",
        "......KWSWWWKKKKSWWWWK......",
    ]

    private static let speakWide: [String] = {
        var rows = speak
        rows[15] = "...KKWWWWWWWKKKKWWWWWSWKK..."
        rows[16] = "....KWWWWWWKKKKKKWWWWWSWK..."
        rows[17] = ".....KWWWWWWKPPPKWWWWSWK...."
        return rows
    }()

    /// Left paw forward and right paw lifted.
    private static let walkA: [String] = {
        var rows = idleA
        rows[30] = "....KKWWWWWKKKKKWWWWWKK....."
        rows[31] = ".....KWSWWWKKK.............."
        return rows
    }()

    /// Right paw forward and left paw lifted.
    private static let walkB: [String] = {
        var rows = idleA
        rows[30] = "......KWWWWKKKKKWWWWWKK....."
        rows[31] = "...........KKKKKSWWWWK......"
        return rows
    }()

    private static let teeRows: [String] = [
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        ".........KKKKKKKKKK.........",
        "........KKKKQQQQKKKK........",
        "........KDDDLLLLDDDK........",
        "........KDDDLDDDDDDK........",
        "........KDDDLLLDDDDK........",
        "........KDDDDDDLDDDK........",
        "........KDDDLLLLDDDK........",
        "........KKKKKKKKKKKK........",
        "............................",
        "............................",
        "............................",
    ]

    private static let glassesRows: [String] = [
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        ".......KKKKK....KKKKK.......",
        ".......KKKKKKKKKKKKKK.......",
        "......KKKKKKKKKKKKKKKK......",
        "......KKKKKKK..KKKKKKK......",
        ".......KKKKK....KKKKK.......",
        "........KKK......KKK........",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
    ]

    // MARK: - Layer building

    private struct ResolvedColors {
        let fur: RGBAColor
        let furShade: RGBAColor
        let accent: RGBAColor
        let accentDeep: RGBAColor
        let ink: RGBAColor
        let tee: RGBAColor
        let glint: RGBAColor
    }

    /// Builds the ordered pixel layers for one pose.
    public static func layers(for pose: PixelStevePose, style: PixelSteveStyle) -> [PixelSteveLayer] {
        guard pose.dissolve > 0.001 else { return [] }
        let colors = resolvedColors(for: style)
        var layers: [PixelSteveLayer] = []

        func addLayer(_ color: RGBAColor, _ cells: [PixelCell]) {
            if !cells.isEmpty {
                layers.append(PixelSteveLayer(color: color, cells: cells))
            }
        }

        let xBase = spriteOriginX
        let yBase = spriteOriginY + pose.bobOffset

        // Pixel halo ring sits behind the ears.
        if style.showsHalo {
            var haloAccent: [PixelCell] = []
            var haloGlint: [PixelCell] = []
            for x in 13...18 where x != 15 && x != 16 {
                haloAccent.append(PixelCell(x: x, y: 1))
            }
            haloGlint.append(PixelCell(x: 15, y: 1))
            haloGlint.append(PixelCell(x: 16, y: 1))
            for y in 2...3 {
                haloAccent.append(PixelCell(x: 12, y: y))
                haloAccent.append(PixelCell(x: 19, y: y))
            }
            haloAccent.append(PixelCell(x: 13, y: 4))
            haloAccent.append(PixelCell(x: 14, y: 4))
            haloAccent.append(PixelCell(x: 17, y: 4))
            haloAccent.append(PixelCell(x: 18, y: 4))
            addLayer(colors.accent, haloAccent)
            addLayer(colors.glint, haloGlint)
        }

        // Ambient purple sparkles around the cat.
        if style.showsAura && !pose.sparkling {
            let ambient: [(x: Int, y: Int)] = [
                (3, 7), (28, 11), (1, 22), (29, 25),
                (7, 2), (23, 32), (0, 15), (29, 6),
            ]
            let glow = style.glowIntensity
            let spotCount = 2 + Int((glow * 3).rounded())
            var cells: [PixelCell] = []
            for index in 0..<spotCount {
                let point = ambient[(index + pose.sparklePhase) % ambient.count]
                cells.append(PixelCell(x: point.x, y: point.y))
            }
            let sparkleColor = RGBAColor(
                red: style.accent.red,
                green: style.accent.green,
                blue: style.accent.blue,
                alpha: 0.35 + 0.55 * glow
            )
            addLayer(sparkleColor, cells)
        }

        appendGrid(
            rows(for: pose.frame),
            xOffset: xBase,
            yOffset: yBase,
            colors: colors,
            dissolve: pose.dissolve,
            layers: &layers
        )

        if style.showsTee {
            appendGrid(
                teeRows,
                xOffset: xBase,
                yOffset: yBase,
                colors: colors,
                dissolve: pose.dissolve,
                layers: &layers
            )
        }

        if style.showsGlasses {
            appendGrid(
                glassesRows,
                xOffset: xBase + pose.headOffsetX,
                yOffset: yBase,
                colors: colors,
                dissolve: pose.dissolve,
                layers: &layers
            )
            var glints: [PixelCell] = []
            for cell in glintCells where isVisible(x: cell.x, y: cell.y, dissolve: pose.dissolve) {
                let x = cell.x + xBase + pose.headOffsetX + pose.glintPhase
                let y = cell.y + yBase
                if x >= 0 && x < virtualColumns && y >= 0 && y < virtualRows {
                    glints.append(PixelCell(x: x, y: y))
                }
            }
            addLayer(colors.glint, glints)
        } else {
            let eyeLayers = eyeCells(pose: pose, xBase: xBase + pose.headOffsetX, yBase: yBase)
            addLayer(colors.ink, eyeLayers.ink)
            addLayer(colors.glint, eyeLayers.glint)
        }

        // Pixel sound bars for listening.
        if pose.showSoundBars {
            let xPositions = [26, 28, 30]
            let heightSets = [
                [3, 5, 4],
                [4, 3, 5],
                [5, 4, 3],
            ]
            let heights = heightSets[pose.soundBarPhase]
            var accentBars: [PixelCell] = []
            var tealBars: [PixelCell] = []
            for (index, x) in xPositions.enumerated() {
                let height = heights[index]
                let cell = PixelCell(x: x, y: 9 - height, width: 1, height: height)
                if index == 1 {
                    tealBars.append(cell)
                } else {
                    accentBars.append(cell)
                }
            }
            addLayer(colors.accent, accentBars)
            addLayer(.steveTeal, tealBars)
        }

        // Thought dots for thinking.
        if pose.thoughtDots > 0 {
            let dotPositions: [(x: Int, y: Int, size: Int)] = [
                (23, 9, 1), (26, 6, 2), (29, 3, 2),
            ]
            var dots: [PixelCell] = []
            var cores: [PixelCell] = []
            for index in 0..<pose.thoughtDots {
                let dot = dotPositions[index]
                dots.append(PixelCell(x: dot.x, y: dot.y, width: dot.size, height: dot.size))
                if dot.size > 1 {
                    cores.append(PixelCell(x: dot.x, y: dot.y))
                }
            }
            addLayer(colors.accent, dots)
            addLayer(colors.glint, cores)
        }

        // Burst sparkles for hops and teleport transitions.
        if pose.sparkling {
            let burst: [(x: Int, y: Int, size: Int)] = [
                (1, 10, 1), (28, 8, 2), (3, 25, 1), (27, 28, 2),
                (8, 2, 1), (22, 32, 2), (1, 31, 1), (29, 19, 1),
            ]
            var whiteCells: [PixelCell] = []
            var accentCells: [PixelCell] = []
            var tealCells: [PixelCell] = []
            for (index, point) in burst.enumerated() {
                let cell = PixelCell(x: point.x, y: point.y, width: point.size, height: point.size)
                switch index % 3 {
                case 0: whiteCells.append(cell)
                case 1: accentCells.append(cell)
                default: tealCells.append(cell)
                }
            }
            addLayer(colors.glint, whiteCells)
            addLayer(colors.accent, accentCells)
            addLayer(.steveTeal, tealCells)
        }

        return layers
    }

    private static func resolvedColors(for style: PixelSteveStyle) -> ResolvedColors {
        let ink = RGBAColor.pixelInk
        let shadeAmount: Double
        switch style.material {
        case .matte: shadeAmount = 0.30
        case .glossy: shadeAmount = 0.22
        case .metallic: shadeAmount = 0.16
        case .glass: shadeAmount = 0.12
        }
        return ResolvedColors(
            fur: style.primary,
            furShade: blend(style.primary, toward: RGBAColor(red: 0.10, green: 0.10, blue: 0.12), amount: shadeAmount),
            accent: style.accent,
            accentDeep: blend(style.accent, toward: ink, amount: 0.38),
            ink: ink,
            tee: RGBAColor(red: 0.13, green: 0.13, blue: 0.15),
            glint: RGBAColor(red: 0.96, green: 0.93, blue: 1.0)
        )
    }

    private static func blend(_ color: RGBAColor, toward other: RGBAColor, amount: Double) -> RGBAColor {
        let t = min(max(amount, 0), 1)
        return RGBAColor(
            red: color.red + (other.red - color.red) * t,
            green: color.green + (other.green - color.green) * t,
            blue: color.blue + (other.blue - color.blue) * t,
            alpha: color.alpha + (other.alpha - color.alpha) * t
        )
    }

    private static func color(for token: Character, colors: ResolvedColors) -> RGBAColor? {
        switch token {
        case "W": return colors.fur
        case "S": return colors.furShade
        case "P": return colors.accent
        case "Q": return colors.accentDeep
        case "K": return colors.ink
        case "D": return colors.tee
        case "L": return colors.glint
        default: return nil
        }
    }

    private static func appendGrid(
        _ grid: [String],
        xOffset: Int,
        yOffset: Int,
        colors: ResolvedColors,
        dissolve: Double,
        layers: inout [PixelSteveLayer]
    ) {
        var order: [RGBAColor] = []
        var buckets: [RGBAColor: [PixelCell]] = [:]
        for (rowIndex, row) in grid.enumerated() {
            for (columnIndex, token) in row.enumerated() {
                guard let resolved = color(for: token, colors: colors) else { continue }
                guard isVisible(x: columnIndex, y: rowIndex, dissolve: dissolve) else { continue }
                let x = columnIndex + xOffset
                let y = rowIndex + yOffset
                guard x >= 0, x < virtualColumns, y >= 0, y < virtualRows else { continue }
                if buckets[resolved] == nil {
                    order.append(resolved)
                }
                buckets[resolved, default: []].append(PixelCell(x: x, y: y))
            }
        }
        for resolved in order {
            if let cells = buckets[resolved], !cells.isEmpty {
                layers.append(PixelSteveLayer(color: resolved, cells: cells))
            }
        }
    }

    private static func eyeCells(
        pose: PixelStevePose,
        xBase: Int,
        yBase: Int
    ) -> (ink: [PixelCell], glint: [PixelCell]) {
        var ink: [PixelCell] = []
        var glint: [PixelCell] = []

        func append(_ list: inout [PixelCell], _ x: Int, _ y: Int) {
            let gridX = x - xBase
            let gridY = y - yBase
            guard isVisible(x: gridX + 6, y: gridY + 8, dissolve: pose.dissolve) else { return }
            let virtualX = x
            let virtualY = y
            guard virtualX >= 0, virtualX < virtualColumns, virtualY >= 0, virtualY < virtualRows else { return }
            list.append(PixelCell(x: virtualX, y: virtualY))
        }

        switch pose.eyes {
        case .open:
            for x in [8, 9, 18, 19] {
                append(&ink, xBase + x, yBase + 11)
                append(&ink, xBase + x, yBase + 12)
            }
            append(&glint, xBase + 8, yBase + 11)
            append(&glint, xBase + 18, yBase + 11)
        case .blink:
            for x in [8, 9, 18, 19] {
                append(&ink, xBase + x, yBase + 12)
            }
        case .happy:
            for (x, y) in [(8, 12), (9, 11), (10, 12), (17, 12), (18, 11), (19, 12)] {
                append(&ink, xBase + x, yBase + y)
            }
        }
        return (ink, glint)
    }

    private static func isVisible(x: Int, y: Int, dissolve: Double) -> Bool {
        if dissolve >= 0.999 { return true }
        if dissolve <= 0.001 { return false }
        let hash = ((x * 31 + y * 17 + 7) % 29 + 29) % 29
        let threshold = Double(hash + 1) / 30.0
        return dissolve >= threshold
    }
}

/// SwiftUI view that draws one pixel-Steve pose with crisp blocks.
public struct PixelSteveSpriteView: View {
    public var pose: PixelStevePose
    public var style: PixelSteveStyle
    public var hidesFromAccessibility: Bool

    public init(pose: PixelStevePose, style: PixelSteveStyle, hidesFromAccessibility: Bool = true) {
        self.pose = pose
        self.style = style
        self.hidesFromAccessibility = hidesFromAccessibility
    }

    public var body: some View {
        GeometryReader { proxy in
            let layout = PixelSteveLayout(size: proxy.size)
            let layers = PixelSteveArt.layers(for: pose, style: style)
            ZStack(alignment: .topLeading) {
                ForEach(Array(layers.enumerated()), id: \.offset) { item in
                    PixelCellsShape(cells: item.element.cells, layout: layout)
                        .fill(item.element.color.color)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .accessibilityHidden(hidesFromAccessibility)
    }
}
