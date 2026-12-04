import CoreGraphics

public struct CardShadow: Sendable, Hashable {
    public let offsetY: CGFloat
    public let blur: CGFloat
    public let alpha: CGFloat
}

/// pli's rest and overlay elevations (SPEC 15.4) and the top highlight of a card, per palette.
public enum Depth {
    public static func rest(_ appearance: Appearance) -> [CardShadow] {
        switch appearance {
        // On the ink ground a resting card is lifted by its surface step and hairline, not a shadow.
        case .graphite: []
        case .day: [CardShadow(offsetY: 1, blur: 2, alpha: 0.10), CardShadow(offsetY: 3, blur: 6, alpha: 0.06)]
        }
    }

    public static func overlay(_ appearance: Appearance) -> [CardShadow] {
        switch appearance {
        case .graphite:
            [CardShadow(offsetY: 2, blur: 4, alpha: 0.36), CardShadow(offsetY: 8, blur: 16, alpha: 0.40),
             CardShadow(offsetY: 16, blur: 32, alpha: 0.50)]
        case .day:
            [CardShadow(offsetY: 2, blur: 4, alpha: 0.08), CardShadow(offsetY: 8, blur: 16, alpha: 0.08),
             CardShadow(offsetY: 16, blur: 32, alpha: 0.10)]
        }
    }

    public static func highlightAlpha(_ appearance: Appearance) -> CGFloat {
        appearance == .graphite ? 0.04 : 0.55
    }

    /// The card's top highlight and the board's lift target are white in both palettes.
    public static let highlight = SRGB(hex: 0xFFFFFF)

    public static func ink(_ appearance: Appearance) -> SRGB {
        appearance == .graphite ? SRGB(hex: 0x000000) : appearance.colors.text
    }

    public static func overlayFill(_ appearance: Appearance) -> SRGB {
        appearance == .graphite ? appearance.colors.surfaceRaised : appearance.colors.surfaceLifted
    }
}
