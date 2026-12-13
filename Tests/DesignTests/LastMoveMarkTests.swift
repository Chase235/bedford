import Foundation
import Testing

@testable import Design

private func ratio(_ a: SRGB, _ b: SRGB) -> Double {
    let (x, y) = (BoardThemeColors.luminance(a), BoardThemeColors.luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

/// Euclidean distance in OKLab (Ottosson 2020). A just noticeable difference is about 0.02.
private func oklabDistance(_ a: SRGB, _ b: SRGB) -> Double {
    func lab(_ c: SRGB) -> [Double] {
        let rgb = BoardThemeColors.linear(c)
        let l = cbrt(0.4122214708 * rgb[0] + 0.5363325363 * rgb[1] + 0.0514459929 * rgb[2])
        let m = cbrt(0.2119034982 * rgb[0] + 0.6806995451 * rgb[1] + 0.1073969566 * rgb[2])
        let s = cbrt(0.0883024619 * rgb[0] + 0.2817188376 * rgb[1] + 0.6299787005 * rgb[2])
        return [
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
        ]
    }
    return sqrt(zip(lab(a), lab(b)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +))
}

@Suite struct LastMoveMarkTests {
    private static let white = SRGB(hex: 0xFFFFFF)

    private static func marks(_ colors: BoardThemeColors, increased: Bool) -> [(name: String, color: SRGB)] {
        [
            ("landing", colors.lastMoveMark(onLight: true, landing: true, increasedContrast: increased)),
            ("origin on light", colors.lastMoveMark(onLight: true, landing: false, increasedContrast: increased)),
            ("origin on dark", colors.lastMoveMark(onLight: false, landing: false, increasedContrast: increased)),
        ]
    }

    @Test("Every piece clears 3 to 1 on both marks, with and without Increase Contrast", arguments: BoardTheme.allCases)
    func pieces(theme: BoardTheme) {
        let colors = theme.colors
        for increased in [false, true] {
            let light = increased ? Self.white : colors.pieceLight
            for mark in Self.marks(colors, increased: increased) {
                #expect(ratio(light, mark.color) >= 3, "\(theme) light piece on \(mark.name): \(ratio(light, mark.color))")
                #expect(ratio(colors.pieceDark, mark.color) >= 3, "\(theme) dark piece on \(mark.name): \(ratio(colors.pieceDark, mark.color))")
            }
        }
    }

    /// The landing stands at least five noticeable steps from both squares, and the origin three from both, so neither
    /// passes for the other square of the checker.
    @Test("Both marks stand clear of both square tones in OKLab", arguments: BoardTheme.allCases)
    func distance(theme: BoardTheme) {
        let colors = theme.colors
        for increased in [false, true] {
            for mark in Self.marks(colors, increased: increased) {
                let floor = mark.name == "landing" ? 0.10 : 0.06
                for tone in [colors.squareLight, colors.squareDark] {
                    let d = oklabDistance(mark.color, tone)
                    #expect(d >= floor, "\(theme) \(mark.name) is \(d) from \(tone)")
                }
            }
        }
    }

    @Test("The landing takes the mark whole and the origin a share of it")
    func shares() {
        let colors = BoardTheme.green.colors
        #expect(colors.lastMoveMark(onLight: false, landing: true) == colors.lastMove)
        #expect(colors.lastMoveMark(onLight: true, landing: false) == CheckInk.blend(colors.squareLight, colors.lastMove, 0.6))
        #expect(BoardAlpha.lastMoveIncreased > BoardAlpha.lastMove)
    }
}
