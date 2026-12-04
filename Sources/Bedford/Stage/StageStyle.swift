import AppKit
import Design
import QuartzCore

/// A layer that never animates on its own.
class QuietLayer: CALayer {
    override func action(forKey event: String) -> (any CAAction)? { NSNull() }
}

final class QuietTextLayer: CATextLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

final class QuietShapeLayer: CAShapeLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

/// Design's type roles as the faces AppKit draws. Made once.
@MainActor
enum Faces {
    private static var cache: [TypeRole: NSFont] = [:]

    static func font(_ role: TypeRole) -> NSFont {
        if let held = cache[role] { return held }
        let made: NSFont
        switch role.face {
        case .sfPro: made = NSFont.systemFont(ofSize: role.size)
        case .sfMono: made = NSFont.monospacedSystemFont(ofSize: role.size, weight: .regular)
        case .newYork:
            let base = NSFont.systemFont(ofSize: role.size)
            let serif = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
            made = NSFont(descriptor: serif, size: role.size) ?? base
        }
        cache[role] = made
        return made
    }

    static func lineHeight(_ role: TypeRole) -> CGFloat {
        let f = font(role)
        return (f.ascender - f.descender + f.leading).rounded(.up)
    }

    /// The width of a string in the role's face, for placing neighbours.
    static func width(_ text: String, _ role: TypeRole) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font(role), .kern: role.size * role.tracking]).width)
    }

    /// One glyph's advance in a mono face, since every glyph there is the same width.
    static func advance(_ role: TypeRole) -> CGFloat { font(role).maximumAdvancement.width }
}

extension ColorTokens {
    func cg(_ token: ColorToken, alpha: CGFloat = 1) -> CGColor { self[token].cgColor(alpha: alpha) }
}

extension Design.Appearance {
    /// The system's light or dark, through Design's two palettes.
    @MainActor
    static func current(of appearance: NSAppearance) -> Design.Appearance {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .graphite : .day
    }
}

/// Draws a string into a quiet text layer in a type role. The layer never animates.
@MainActor
enum Ink {
    static func set(
        _ layer: CATextLayer, _ text: String, role: TypeRole, colors: ColorTokens, scale: CGFloat,
        alignment: CATextLayerAlignmentMode = .left, color: CGColor? = nil
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.font = Faces.font(role)
        layer.fontSize = role.size
        layer.foregroundColor = color ?? colors.cg(role.color)
        layer.contentsScale = scale
        layer.truncationMode = .middle
        layer.alignmentMode = alignment
        layer.isWrapped = false
        layer.string = text
        CATransaction.commit()
    }
}
