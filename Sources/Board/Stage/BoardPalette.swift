import CoreGraphics
import Design
import Rules

/// A square tinted over its own tone.
struct SquareTint: Equatable {
    var square: Square
    var color: SRGB
    var alpha: CGFloat
}

enum TintKind: Equatable {
    case placed
    case sent
}

struct BoardPalette {
    let appearance: Appearance
    let theme: BoardTheme
    let increasedContrast: Bool
    let tokens: ColorTokens

    init(_ appearance: Appearance, theme: BoardTheme = .green, increasedContrast: Bool = false) {
        self.appearance = appearance
        self.theme = theme
        self.increasedContrast = increasedContrast
        tokens = appearance.colors
    }

    var squareDark: SRGB { theme.colors.squareDark }
    var squareLight: SRGB { theme.colors.squareLight }

    /// White under Increase Contrast, which widens the light piece's lead on both squares.
    var pieceLight: SRGB { increasedContrast ? SRGB(hex: 0xFFFFFF) : theme.colors.pieceLight }
    var pieceDark: SRGB { theme.colors.pieceDark }

    func tone(of square: Square) -> SRGB {
        (square.file + square.rank) % 2 == 0 ? squareDark : squareLight
    }

    /// A mark's extra width under Increase Contrast.
    var markExtra: CGFloat { increasedContrast ? Metrics.Marks.increasedContrastStroke : 0 }

    func tint(_ kind: TintKind) -> (color: SRGB, alpha: CGFloat) {
        switch kind {
        case .placed: (pieceLight, BoardAlpha.placed)
        case .sent: (tokens.accent, increasedContrast ? BoardAlpha.lastMoveIncreased : BoardAlpha.lastMove)
        }
    }

    /// A marked square takes the other square's value and the tint's hue, drawn opaque, so no piece loses contrast on it.
    func tints(for move: Move?, kind: TintKind) -> [SquareTint] {
        guard let move else { return [] }
        let toward = kind == .sent ? tokens.accent : pieceLight
        let share = increasedContrast ? 0.75 : 0.6
        return [move.from, move.to].map { square in
            let onLight = tone(of: square) == squareLight
            return SquareTint(square: square, color: theme.colors.tint(onLight: onLight, toward: toward, share: share), alpha: 1)
        }
    }

    static func composite(_ tint: SRGB, alpha: CGFloat, over base: SRGB) -> SRGB {
        blend(base, toward: tint, alpha)
    }

    static func blend(_ a: SRGB, toward b: SRGB, _ share: CGFloat) -> SRGB {
        func mix(_ x: UInt8, _ y: UInt8) -> UInt8 {
            UInt8(min(255, max(0, (CGFloat(x) + (CGFloat(y) - CGFloat(x)) * share).rounded())))
        }
        return SRGB(red: mix(a.red, b.red), green: mix(a.green, b.green), blue: mix(a.blue, b.blue))
    }

    static func luminance(_ c: SRGB) -> Double {
        func lin(_ v: UInt8) -> Double {
            let s = Double(v) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
    }

    static func contrast(_ a: SRGB, _ b: SRGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
