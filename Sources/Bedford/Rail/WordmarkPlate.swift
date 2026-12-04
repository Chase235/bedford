import CoreGraphics
import Design
import QuartzCore

/// The plate under the wordmark: the foot of the sidebar card. It spans the card's width, runs to its bottom edge,
/// takes the card's bottom corners and keeps a straight top edge. At rest it fills in the opposite palette's `surface`
/// with the wordmark in that palette's `text`. Under the pointer it cuts through three of the board themes' colors,
/// the wordmark taking each one's piece color, as the Master of None titles cut between colors (Chase, 3 December).
///
/// Two fixed layers, a filled shape and the wordmark's. Nothing animates: each color is a cut.
final class WordmarkPlate: QuietLayer {
    let foot = QuietShapeLayer()
    let wordmark = WordmarkLayer()

    /// The sidebar's palette. The plate draws in the other one.
    var palette: Appearance = .graphite {
        didSet { if palette != oldValue { recolor() } }
    }

    /// True while the pointer is over the plate.
    private(set) var isHighlighted = false
    private var hueTask: Task<Void, Never>?

    /// Where the next hover starts in `hues`, so each hover shows three colors the last one did not.
    @MainActor static var nextHue = 0
    static let beat = 0.15

    /// The board themes' colors, each with the piece color that reads on it, ordered so neighbours differ in hue.
    static let hues: [(fill: SRGB, mark: SRGB)] = {
        let g = BoardTheme.green.colors, l = BoardTheme.lime.colors, s = BoardTheme.slate.colors, d = BoardTheme.sand.colors
        return [
            (g.squareDark, g.pieceLight), (d.squareDark, d.pieceLight), (l.matte, l.pieceDark), (d.squareLight, d.pieceLight),
            (s.squareDark, s.pieceLight), (g.ring, g.pieceDark), (s.ring, s.pieceDark), (g.squareLight, g.pieceLight),
            (d.ring, d.pieceDark), (s.squareLight, s.pieceLight),
        ]
    }()

    private var placed: (size: CGSize, top: CGFloat)?

    override init() {
        super.init()
        addSublayer(foot)
        addSublayer(wordmark)
        recolor()
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Where the plate sits in a card of `card`, counted from the card's top left: the formula's height up from the
    /// bottom edge, with its top edge moved to the nearest device pixel so the straight edge is not soft. A card
    /// shorter than the plate is covered whole.
    static func rect(in card: CGSize, scale: CGFloat) -> CGRect {
        let height = min(card.height, Metrics.Plate.height)
        let top = ((card.height - height) * scale).rounded() / scale
        return CGRect(x: 0, y: top, width: card.width, height: card.height - top)
    }

    /// The wordmark's top left in a plate of `plate`, which puts its optical center at the plate's center.
    static func wordmarkOrigin(in plate: CGSize) -> CGPoint {
        let center = Metrics.Plate.opticalCenter
        return CGPoint(x: plate.width / 2 - center.x, y: plate.height / 2 - center.y)
    }

    func place(in size: CGSize, scale: CGFloat) {
        let rect = Self.rect(in: size, scale: scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = rect
        foot.frame = CGRect(origin: .zero, size: rect.size)
        if placed?.size != size || placed?.top != rect.minY {
            placed = (size, rect.minY)
            foot.path = CardShape.foot(cardSize: size, top: rect.minY, radius: Metrics.cardRadius)
        }
        wordmark.frame = CGRect(origin: Self.wordmarkOrigin(in: rect.size), size: wordmark.bounds.size)
        CATransaction.commit()
    }

    private func recolor() {
        guard !isHighlighted else { return }
        let tokens = palette.opposite.colors
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        foot.fillColor = tokens.surface.cgColor()
        wordmark.appearance = palette.opposite
        wordmark.fillColor = tokens.text.cgColor()
        CATransaction.commit()
    }

    /// Starts or ends the hover. With Reduce Motion the plate takes the third color at once and holds it.
    @MainActor
    func hover(_ on: Bool, reduceMotion: Bool) {
        guard on != isHighlighted else { return }
        isHighlighted = on
        hueTask?.cancel()
        hueTask = nil
        guard on else {
            recolor()
            return
        }
        let start = Self.nextHue
        Self.nextHue = (start + 3) % Self.hues.count
        if reduceMotion {
            show(Self.hues[(start + 2) % Self.hues.count])
            return
        }
        show(Self.hues[start])
        hueTask = Task { @MainActor [weak self] in
            for step in 1...2 {
                try? await Task.sleep(for: .seconds(Self.beat))
                guard let self, !Task.isCancelled, self.isHighlighted else { return }
                self.show(Self.hues[(start + step) % Self.hues.count])
            }
        }
    }

    private func show(_ hue: (fill: SRGB, mark: SRGB)) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        foot.fillColor = hue.fill.cgColor()
        wordmark.fillColor = hue.mark.cgColor()
        CATransaction.commit()
    }
}
