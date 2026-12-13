import CoreGraphics
import Foundation

/// The four board colorways (research/board-themes.md). Each board carries its own; the pieces change with it.
public enum BoardTheme: String, CaseIterable, Sendable, Codable, Hashable {
    case green, lime, slate, sand

    public var name: String {
        switch self {
        case .green: "Green"
        case .lime: "Lime"
        case .slate: "Slate"
        case .sand: "Sand and blue"
        }
    }

    /// The theme after this one, wrapping, for Option-T.
    public var next: BoardTheme {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    public var colors: BoardThemeColors {
        switch self {
        case .green: .green
        case .lime: .lime
        case .slate: .slate
        case .sand: .sand
        }
    }
}

/// One theme's colors. No outline anywhere: every piece clears 3 to 1 on both squares by value alone.
public struct BoardThemeColors: Sendable, Hashable {
    public let pieceLight: SRGB
    public let pieceDark: SRGB
    public let ring: SRGB
    /// The knight's mane groove on a light piece, and on a dark one.
    public let markOnLight: SRGB
    public let markOnDark: SRGB
    public let squareLight: SRGB
    public let squareDark: SRGB
    public let matte: SRGB
    public let coordinates: SRGB
    public let logo: SRGB
    /// The last move's landing square. A hue outside the board's own, at a value where both pieces clear 3 to 1.
    public let lastMove: SRGB

    static let green = BoardThemeColors(
        pieceLight: SRGB(hex: 0xDCEADF), pieceDark: SRGB(hex: 0x12261F), ring: SRGB(hex: 0x8DCB52),
        markOnLight: SRGB(hex: 0x12261F), markOnDark: SRGB(hex: 0x7FA38D),
        squareLight: SRGB(hex: 0x639108), squareDark: SRGB(hex: 0x297B52),
        matte: SRGB(hex: 0x1A1F11), coordinates: SRGB(hex: 0x88957A), logo: SRGB(hex: 0x639108),
        lastMove: SRGB(hex: 0xA06F20))

    static let lime = BoardThemeColors(
        pieceLight: SRGB(hex: 0xDCEADF), pieceDark: SRGB(hex: 0x12261F), ring: SRGB(hex: 0x8DCB52),
        markOnLight: SRGB(hex: 0x12261F), markOnDark: SRGB(hex: 0x7FA38D),
        squareLight: SRGB(hex: 0x639108), squareDark: SRGB(hex: 0x297B52),
        matte: SRGB(hex: 0x9DE409), coordinates: SRGB(hex: 0x1A1F11), logo: SRGB(hex: 0x1A1F11),
        lastMove: SRGB(hex: 0xA06F20))

    static let slate = BoardThemeColors(
        pieceLight: SRGB(hex: 0xE5EAF0), pieceDark: SRGB(hex: 0x141A22), ring: SRGB(hex: 0xD2E5F5),
        markOnLight: SRGB(hex: 0x141A22), markOnDark: SRGB(hex: 0x7D8D9C),
        squareLight: SRGB(hex: 0x75828C), squareDark: SRGB(hex: 0x586D84),
        matte: SRGB(hex: 0x1B2128), coordinates: SRGB(hex: 0x808B97), logo: SRGB(hex: 0x75828C),
        lastMove: SRGB(hex: 0x9A7223))

    static let sand = BoardThemeColors(
        pieceLight: SRGB(hex: 0xF4F1E8), pieceDark: SRGB(hex: 0x101317), ring: SRGB(hex: 0xEADECA),
        markOnLight: SRGB(hex: 0x101317), markOnDark: SRGB(hex: 0x888174),
        squareLight: SRGB(hex: 0x967A51), squareDark: SRGB(hex: 0x43738D),
        matte: SRGB(hex: 0xEEEBE3), coordinates: SRGB(hex: 0x6F6559), logo: SRGB(hex: 0x43738D),
        lastMove: SRGB(hex: 0x5C8427))
}

/// The matte's proportions, in squares: half a square wide, corners rounded by 0.35 of a square, field corners square.
public enum Matte {
    public static let width: CGFloat = 0.5
    public static let radius: CGFloat = 0.35
    /// The wordmark's height in the matte, and its inset from the matte's top right corner of the field.
    public static let logoHeight: CGFloat = 0.16
    /// On the iPhone the board runs to the screen's edges, so its matte thins to a frame and the coordinates move
    /// inside the edge squares.
    public static let phoneWidth: CGFloat = 0.11
}

extension BoardThemeColors {
    /// The origin takes only a share of the mark, so the direction reads at rest.
    public func lastMoveMark(onLight: Bool, landing: Bool, increasedContrast: Bool = false) -> SRGB {
        guard !landing else { return lastMove }
        let share = increasedContrast ? BoardAlpha.lastMoveIncreased : BoardAlpha.lastMove
        return CheckInk.blend(onLight ? squareLight : squareDark, lastMove, Double(share))
    }

    /// A marked square, for the last move or a placed one: its tone turned toward `color`, then set to the other
    /// square's luminance. Both squares sit inside the window where each piece clears 3 to 1, so the swap keeps every
    /// piece legible on a marked square while the square reads as changed in value and in hue.
    public func tint(onLight: Bool, toward color: SRGB, share: Double) -> SRGB {
        let tone = onLight ? squareLight : squareDark
        let target = Self.luminance(onLight ? squareDark : squareLight)
        var linear = zip(Self.linear(tone), Self.linear(color)).map { $0 + ($1 - $0) * share }
        for _ in 0..<4 {
            let now = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
            guard now > 0 else { break }
            linear = linear.map { min(1, $0 * target / now) }
        }
        let bytes = linear.map { v -> UInt8 in
            let s = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
            return UInt8(min(255, max(0, (s * 255).rounded())))
        }
        return SRGB(red: bytes[0], green: bytes[1], blue: bytes[2])
    }

    static func linear(_ c: SRGB) -> [Double] {
        [c.red, c.green, c.blue].map {
            let s = Double($0) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
    }

    static func luminance(_ c: SRGB) -> Double {
        let l = linear(c)
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
}

/// The two colors of a check. Power is the theme's ring; danger is one rose red for every theme, kept short of the
/// saturated red that WCAG 2.3.1 treats as a flash hazard.
public enum CheckInk {
    public static let danger = SRGB(hex: 0xE5484D)

    public static func blend(_ a: SRGB, _ b: SRGB, _ t: Double) -> SRGB {
        func mix(_ x: UInt8, _ y: UInt8) -> UInt8 { UInt8((Double(x) + (Double(y) - Double(x)) * min(max(t, 0), 1)).rounded()) }
        return SRGB(red: mix(a.red, b.red), green: mix(a.green, b.green), blue: mix(a.blue, b.blue))
    }
}
