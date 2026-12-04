import AppKit
import Design
import QuartzCore

/// The evaluation as chess.com and Lichess draw it: a tall bar beside the board with White's share rising from the
/// bottom. It exists only while an evaluation is shown and is never the accent. Its level moves on the mark transition.
@MainActor
final class EvaluationBarView: NSView {
    var appearanceTokens: Design.Appearance = .graphite { didSet { if appearanceTokens != oldValue { paint() } } }
    var whiteIsAtBottom = true { didSet { if whiteIsAtBottom != oldValue { place(animated: false) } } }
    var reduceMotion = false
    private(set) var share: Double?

    private let dark = QuietLayer()
    private let light = QuietLayer()
    private let keyline = QuietLayer()

    /// The bar's edge. The light share is the same cream as the Day ground, so the edge is what makes it a mark.
    static func keylineColor(_ appearance: Design.Appearance) -> SRGB { appearance.colors.textFaint }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(dark)
        layer?.addSublayer(light)
        layer?.addSublayer(keyline)
        isHidden = true
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel("Evaluation")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        place(animated: false)
    }

    /// Shows the bar at `share`, or removes it at once when nil.
    func show(share next: Double?, words: String? = nil) {
        guard let next else {
            share = nil
            isHidden = true
            return
        }
        let wasShown = share != nil
        share = min(max(next, 0), 1)
        isHidden = false
        setAccessibilityValue(words)
        paint()
        place(animated: wasShown && !reduceMotion)
    }

    /// The light share's height in points, whole so the edge lands on a pixel.
    var lightHeight: CGFloat { ((share ?? 0) * bounds.height).rounded() }

    private func paint() {
        let colors = appearanceTokens.colors
        withoutImplicitActions {
            dark.backgroundColor = colors.pieceDark.cgColor()
            light.backgroundColor = colors.pieceLight.cgColor()
            keyline.backgroundColor = nil
            keyline.borderWidth = 1
            keyline.borderColor = Self.keylineColor(appearanceTokens).cgColor()
        }
    }

    private func place(animated: Bool) {
        let height = lightHeight
        let y = whiteIsAtBottom ? bounds.height - height : 0
        let target = CGRect(x: 0, y: y, width: bounds.width, height: height)
        let before = light.presentation()?.frame ?? light.frame
        withoutImplicitActions {
            dark.frame = bounds
            keyline.frame = bounds
            light.frame = target
        }
        guard animated, before != target else { return }
        let c = Motion.markCurve
        let timing = CAMediaTimingFunction(controlPoints: c.x1, c.y1, c.x2, c.y2)
        for (path, from, to) in [
            ("bounds.size.height", before.height, target.height),
            ("position.y", before.midY, target.midY),
        ] {
            let move = CABasicAnimation(keyPath: path)
            move.fromValue = from
            move.toValue = to
            move.duration = Motion.markDuration
            move.timingFunction = timing
            light.add(move, forKey: path)
        }
    }

    private func withoutImplicitActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
