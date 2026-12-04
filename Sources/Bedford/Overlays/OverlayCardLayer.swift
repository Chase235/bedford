import AppKit
import Design

/// A card at rest or overlay elevation, from shadow plates that cast from an explicit path, a fill, a hairline and the
/// top highlight. Every part is a fixed layer. Nothing animates and nothing is rasterized, and no shadow is taken from
/// layer alpha.
final class OverlayCardLayer: QuietLayer {
    enum Level { case rest, overlay }

    var ink = OverlayInk() {
        didSet { if ink != oldValue { recolor(); castShadows() } }
    }

    var level: Level = .rest {
        didSet { if level != oldValue { rebuildPlates(); recolor(); castShadows() } }
    }

    private let stack = QuietLayer()
    private let fill = QuietLayer()
    private let hairline = QuietLayer()
    private let highlight = QuietLayer()
    private var plates: [QuietLayer] = []
    private var isJoined = false

    override init() {
        super.init()
        masksToBounds = false
        addSublayer(stack)
        for layer in [fill, hairline] {
            layer.cornerCurve = .continuous
            layer.cornerRadius = Metrics.cardRadius
        }
        hairline.borderWidth = OverlayMetrics.hairline
        stack.addSublayer(fill)
        stack.addSublayer(hairline)
        stack.addSublayer(highlight)
        rebuildPlates()
        recolor()
    }

    /// Core Animation copies a layer for its presentation tree.
    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSublayers() {
        super.layoutSublayers()
        withoutActions {
            stack.frame = bounds
            stack.isGeometryFlipped = !contentsAreFlipped()
            let local = CGRect(origin: .zero, size: bounds.size)
            for layer in plates + [fill, hairline] { layer.frame = local }
            let radius = min(Metrics.cardRadius, min(bounds.width, bounds.height) / 2)
            fill.cornerRadius = radius
            hairline.cornerRadius = radius
            let edge = OverlayMetrics.hairline
            highlight.frame = CGRect(x: radius, y: edge, width: max(0, bounds.width - 2 * radius), height: edge)
        }
        if superlayer != nil {
            isJoined = true
            castShadows()
        }
    }

    private var shadows: [CardShadow] {
        level == .rest ? Depth.rest(ink.appearance) : Depth.overlay(ink.appearance)
    }

    private func rebuildPlates() {
        for plate in plates { plate.removeFromSuperlayer() }
        plates = shadows.map { _ in QuietLayer() }
        for plate in plates { stack.insertSublayer(plate, below: fill) }
        setNeedsLayout()
    }

    private func recolor() {
        withoutActions {
            fill.backgroundColor = level == .overlay ? Depth.overlayFill(ink.appearance).cgColor() : ink.cg(.surface)
            hairline.borderColor = ink.cg(level == .overlay ? .hairlineActive : .hairline)
            highlight.backgroundColor = Depth.highlight.cgColor(alpha: Depth.highlightAlpha(ink.appearance))
        }
    }

    /// One light overhead: each plate falls straight down the top-down stack by its offset, with Core Animation's
    /// radius at half the blur.
    private func castShadows() {
        guard isJoined else { return }
        withoutActions {
            let local = CGRect(origin: .zero, size: bounds.size)
            let radius = min(Metrics.cardRadius, min(bounds.width, bounds.height) / 2)
            let path = CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: nil)
            for (plate, shadow) in zip(plates, shadows) {
                plate.shadowPath = path
                plate.shadowColor = Depth.ink(ink.appearance).cgColor()
                plate.shadowOpacity = Float(shadow.alpha)
                plate.shadowRadius = shadow.blur / 2
                plate.shadowOffset = CGSize(width: 0, height: shadow.offsetY)
            }
        }
    }
}
