import CoreGraphics

/// Eight bits a channel in sRGB.
public struct SRGB: Sendable, Hashable, CustomStringConvertible {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `0xRRGGBB`. A value past 24 bits traps.
    public init(hex: UInt32) {
        self.init(red: UInt8(hex >> 16), green: UInt8(hex >> 8 & 0xFF), blue: UInt8(hex & 0xFF))
    }

    public var description: String {
        let digits = String(UInt32(red) << 16 | UInt32(green) << 8 | UInt32(blue), radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: 6 - digits.count) + digits
    }

    public func cgColor(alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
    }
}

/// pli follows the system between the two palettes.
public enum Appearance: Sendable, CaseIterable {
    case graphite
    case day

    /// The other palette, which the sidebar's plate draws in.
    public var opposite: Appearance { self == .graphite ? .day : .graphite }
}

/// pli's token names, as SPEC 15.1 spells them.
public enum ColorToken: String, Sendable, CaseIterable {
    case bg, grid, surface, surfaceRaised, surfaceLifted, rowHover, hairline, hairlineActive
    case text, textDim, textFaint, accent, accentText, diffAdd, diffDel
}

/// Fifteen semantic colors (pli's in Day, Ink in graphite) and Bedford's six board tokens (spec/03), which are the same in both palettes.
public struct ColorTokens: Sendable, Hashable {
    public let bg: SRGB
    public let grid: SRGB
    public let surface: SRGB
    public let surfaceRaised: SRGB
    public let surfaceLifted: SRGB
    public let rowHover: SRGB
    public let hairline: SRGB
    public let hairlineActive: SRGB
    public let text: SRGB
    public let textDim: SRGB
    /// 4.5 to 1 or better on `bg`, `surface`, `surfaceRaised` and `rowHover` in both palettes.
    public let textFaint: SRGB
    /// The last move's tint on the board, and nothing else.
    public let accent: SRGB
    public let accentText: SRGB
    public let diffAdd: SRGB
    public let diffDel: SRGB

    public let squareDark = SRGB(hex: 0x66615A)
    public let squareLight = SRGB(hex: 0x8D877E)
    public let pieceLight = SRGB(hex: 0xF2EEE8)
    public let pieceDark = SRGB(hex: 0x121110)
    /// The seat under legal marks, the target frame and the check ring.
    public let keyline = SRGB(hex: 0x131211)
    /// `pieceLight`, drawn at `BoardAlpha.arrow`.
    public let arrow = SRGB(hex: 0xF2EEE8)
    /// Increase Contrast: the light square lifted toward white by a tenth, and white pieces. White on the lifted
    /// square reads 3.05 to 1, which is as far as the gap between the squares can widen.
    public let squareLightIncreased = SRGB(hex: 0x98938B)
    public let pieceLightIncreased = SRGB(hex: 0xFFFFFF)

    public subscript(token: ColorToken) -> SRGB {
        switch token {
        case .bg: bg
        case .grid: grid
        case .surface: surface
        case .surfaceRaised: surfaceRaised
        case .surfaceLifted: surfaceLifted
        case .rowHover: rowHover
        case .hairline: hairline
        case .hairlineActive: hairlineActive
        case .text: text
        case .textDim: textDim
        case .textFaint: textFaint
        case .accent: accent
        case .accentText: accentText
        case .diffAdd: diffAdd
        case .diffDel: diffDel
        }
    }

    /// Ink, shared with the iPhone: cool neutrals on hue 250 in place of pli's warm graphite, whose #131211 ground
    /// measured 1.007 to 1 against Lichess's. The accent stays gold because on the Mac it tints the board's last move
    /// and nothing else. Source: research/reports/Bedford mobile design language.md.
    public static let graphite = ColorTokens(
        bg: SRGB(hex: 0x090D10), grid: SRGB(hex: 0x1F2329), surface: SRGB(hex: 0x101418),
        surfaceRaised: SRGB(hex: 0x181C21), surfaceLifted: SRGB(hex: 0x20252A), rowHover: SRGB(hex: 0x181C21),
        hairline: SRGB(hex: 0x272C31), hairlineActive: SRGB(hex: 0x33393E),
        text: SRGB(hex: 0xEAEDF0), textDim: SRGB(hex: 0xA8AFB5), textFaint: SRGB(hex: 0x878E96),
        accent: SRGB(hex: 0xD4BC82), accentText: SRGB(hex: 0xD4BC82),
        diffAdd: SRGB(hex: 0x71D6A3), diffDel: SRGB(hex: 0xEE8489)
    )

    public static let day = ColorTokens(
        bg: SRGB(hex: 0xECE6DE), grid: SRGB(hex: 0xD2CABF), surface: SRGB(hex: 0xF6F1EA),
        surfaceRaised: SRGB(hex: 0xE8E1D7), surfaceLifted: SRGB(hex: 0xFCF9F5), rowHover: SRGB(hex: 0xEFE9E0),
        hairline: SRGB(hex: 0xDDD5CA), hairlineActive: SRGB(hex: 0xC9BFB2),
        text: SRGB(hex: 0x38342F), textDim: SRGB(hex: 0x59554D), textFaint: SRGB(hex: 0x6A645D),
        accent: SRGB(hex: 0xC4623B), accentText: SRGB(hex: 0x87400B),
        diffAdd: SRGB(hex: 0x446F41), diffDel: SRGB(hex: 0x9F4D39)
    )
}

extension Appearance {
    public var colors: ColorTokens {
        switch self {
        case .graphite: .graphite
        case .day: .day
        }
    }
}

/// Opacities of the board's tinted marks.
public enum BoardAlpha {
    public static let lastMove: CGFloat = 0.40
    public static let placed: CGFloat = 0.32
    /// Under Increase Contrast the accent tint on the last move is stronger, so it holds on grey squares in Day.
    public static let lastMoveIncreased: CGFloat = 0.55
    public static let arrow: CGFloat = 0.70
}
