import Foundation
import Testing

@testable import Design

private func luminance(_ c: SRGB) -> Double {
    func lin(_ v: UInt8) -> Double {
        let s = Double(v) / 255
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
}

private func ratio(_ a: SRGB, _ b: SRGB) -> Double {
    let (x, y) = (luminance(a), luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

@Suite struct TextContrastTests {
    @Test(
        "Every text token holds 4.5 to 1 on bg, surface, surfaceRaised and rowHover in both palettes",
        arguments: Appearance.allCases)
    func textTokens(appearance: Appearance) {
        let colors = appearance.colors
        let text: [ColorToken] = [.text, .textDim, .textFaint, .accentText, .diffAdd, .diffDel]
        let grounds: [ColorToken] = [.bg, .surface, .surfaceRaised, .rowHover]
        for token in text {
            for ground in grounds {
                let value = ratio(colors[token], colors[ground])
                #expect(value >= 4.5, "\(appearance) \(token) on \(ground) is \(value)")
            }
        }
    }
}
