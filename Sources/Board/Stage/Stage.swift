import AppKit
import Design
import QuartzCore
import Rules

/// What the mark layers show. The view fills it in and the stage draws it.
struct MarkSpec: Equatable {
    var tints: [SquareTint] = []
    var legalEmpty: [Square] = []
    var legalCapture: [Square] = []
    var check: Square?
    var frames: [Square] = []
    var arrows: [BoardArrow] = []
    var marks: [Square] = []
}

/// The layer tree the board draws on: card, tints, marks, shadows, pieces, arrows, plates and picker.
@MainActor
final class Stage {
    /// The view's own layer. The view positions it, so the stage never sets its geometry.
    let rootLayer = QuietLayer()
    /// Everything the stage draws, in board coordinates from the origin.
    let content = QuietLayer()
    let card = QuietLayer()
    let tintsLayer = QuietLayer()
    let marksLayer = QuietLayer()
    let shadowsLayer = QuietLayer()
    let piecesLayer = QuietLayer()
    /// Above the pieces, so the head of a capture arrow is not hidden by the piece it points at.
    let arrowsLayer = QuietLayer()
    let plateLayer = QuietLayer()
    let overlayLayer = QuietLayer()

    private(set) var geometry = BoardGeometry(q: 0, orientation: .white)
    private(set) var scale: CGFloat = 2
    private(set) var palette = BoardPalette(.graphite)

    init() {
        content.anchorPoint = .zero
        rootLayer.addSublayer(content)
        for layer in [card, tintsLayer, marksLayer, shadowsLayer, piecesLayer, arrowsLayer, plateLayer, overlayLayer] {
            content.addSublayer(layer)
        }
    }

    var side: CGFloat { geometry.side }

    func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: side - r.maxY, width: r.width, height: r.height) }
    func up(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: side - p.y) }

    func configure(geometry: BoardGeometry, scale: CGFloat, palette: BoardPalette) {
        self.geometry = geometry
        self.scale = scale
        self.palette = palette
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        content.bounds = bounds
        content.position = .zero
        for layer in [card, tintsLayer, marksLayer, shadowsLayer, piecesLayer, arrowsLayer, plateLayer, overlayLayer] {
            layer.frame = bounds
            layer.contentsScale = scale
        }
        buildCard()
    }

    /// The field alone, with square corners. The app draws the matte, its shadow and its corners behind the board.
    private func buildCard() {
        card.sublayers = nil
        let face = QuietLayer()
        face.frame = CGRect(x: 0, y: 0, width: side, height: side)
        face.contents = boardImage()
        face.contentsScale = scale
        card.addSublayer(face)
    }

    private func boardImage() -> CGImage? {
        let n = Int((side * scale).rounded())
        guard n > 0,
            let ctx = CGContext(
                data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        for square in Square.all {
            ctx.setFillColor(palette.tone(of: square).cgColor())
            ctx.fill(up(geometry.rect(square)))
        }
        return ctx.makeImage()
    }

    func draw(_ spec: MarkSpec) {
        let q = geometry.q
        let extra = palette.markExtra
        let tokens = palette.tokens
        tintsLayer.sublayers = nil
        for t in spec.tints {
            let layer = QuietLayer()
            layer.frame = up(geometry.rect(t.square))
            layer.backgroundColor = t.color.cgColor(alpha: t.alpha)
            tintsLayer.addSublayer(layer)
        }
        arrowsLayer.sublayers = nil
        for arrow in spec.arrows {
            arrowsLayer.addSublayer(
                shape(
                    arrowPath(arrow, extra: extra), fill: tokens.arrow.cgColor(alpha: BoardAlpha.arrow),
                    stroke: tokens.keyline.cgColor(), width: Metrics.Marks.arrowKeyline + extra))
        }
        marksLayer.sublayers = nil
        func add(_ path: CGPath, fill: CGColor? = nil, stroke: CGColor? = nil, width: CGFloat = 1) {
            marksLayer.addSublayer(shape(path, fill: fill, stroke: stroke, width: width))
        }
        func seated(_ path: CGPath, width: CGFloat) {
            add(path, stroke: tokens.keyline.cgColor(), width: width + 2)
            add(path, stroke: palette.pieceLight.cgColor(), width: width)
        }
        func ring(_ square: Square) -> CGPath {
            let r = up(geometry.rect(square))
            let d = q * Metrics.Marks.ring
            return CGPath(ellipseIn: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d), transform: nil)
        }
        for square in spec.marks { seated(ring(square), width: Metrics.Marks.ringStroke + extra) }
        for square in spec.legalEmpty {
            let r = up(geometry.rect(square))
            let d = q * Metrics.Marks.legalDot + extra
            add(
                CGPath(ellipseIn: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d), transform: nil),
                fill: tokens.keyline.cgColor())
        }
        for square in spec.legalCapture {
            add(ring(square), stroke: tokens.keyline.cgColor(), width: Metrics.Marks.ringStroke + extra)
        }
        if let check = spec.check { seated(ring(check), width: Metrics.Marks.ringStroke + extra) }
        for square in spec.frames {
            let inset = Metrics.Marks.frameInset
            seated(
                CGPath(rect: up(geometry.rect(square)).insetBy(dx: inset, dy: inset), transform: nil),
                width: Metrics.Marks.frameStroke + extra)
        }
    }

    private func shape(_ path: CGPath, fill: CGColor? = nil, stroke: CGColor? = nil, width: CGFloat = 1) -> QuietShape {
        let s = QuietShape()
        s.path = path
        s.fillColor = fill
        s.strokeColor = stroke
        s.lineWidth = width
        s.lineJoin = .round
        s.contentsScale = scale
        return s
    }

    /// The shaft starts at the rim of a small circle round the first centre, so arrows leaving one square stay apart.
    /// The head ends at the centre of the last square.
    private func arrowPath(_ arrow: BoardArrow, extra: CGFloat) -> CGPath {
        let center = up(geometry.center(arrow.from))
        let b = up(geometry.center(arrow.to))
        let q = geometry.q
        let full = hypot(b.x - center.x, b.y - center.y)
        let path = CGMutablePath()
        guard full > 1 else { return path }
        let d = CGPoint(x: (b.x - center.x) / full, y: (b.y - center.y) / full)
        let tail = min(q * Metrics.Marks.arrowTail, full / 2)
        let a = CGPoint(x: center.x + d.x * tail, y: center.y + d.y * tail)
        let length = full - tail
        let n = CGPoint(x: -d.y, y: d.x)
        let shaft = q * Metrics.Marks.arrowShaft + extra
        let headLength = min(length, q * 0.34), headHalf = q * 0.21
        let base = CGPoint(x: b.x - d.x * headLength, y: b.y - d.y * headLength)
        func p(_ o: CGPoint, _ k: CGFloat) -> CGPoint { CGPoint(x: o.x + n.x * k, y: o.y + n.y * k) }
        path.addLines(between: [
            p(a, shaft / 2), p(base, shaft / 2), p(base, headHalf), b, p(base, -headHalf), p(base, -shaft / 2),
            p(a, -shaft / 2),
        ])
        path.closeSubpath()
        return path
    }

    func drawPlates(_ plates: [ResultPlate]) {
        plateLayer.sublayers = nil
        let role = TypeRoles.resultMark
        let font = NSFont.monospacedSystemFont(ofSize: role.size, weight: .regular)
        let lineHeight = ceil(font.ascender - font.descender + font.leading) + 1
        for plate in plates {
            let tag: String
            switch plate.score {
            case .one: tag = "1"
            case .zero: tag = "0"
            case .half: tag = "\u{00BD}"
            }
            let r = up(geometry.rect(plate.square))
            let h = lineHeight + 2
            let w = max(h, ceil((tag as NSString).size(withAttributes: [.font: font]).width) + 12)
            let box = CGRect(x: r.maxX - w - 4, y: r.maxY - h - 4, width: w, height: h)
            let back = QuietLayer()
            back.frame = box
            back.backgroundColor = palette.tokens.surfaceRaised.cgColor()
            back.cornerRadius = h / 2
            plateLayer.addSublayer(back)
            let text = QuietText()
            text.string = tag
            text.font = font as CTFont
            text.fontSize = font.pointSize
            text.foregroundColor = palette.tokens[role.color].cgColor()
            text.alignmentMode = .center
            text.contentsScale = scale
            text.frame = CGRect(x: box.minX, y: box.midY - lineHeight / 2, width: w, height: lineHeight)
            plateLayer.addSublayer(text)
        }
    }

    /// The promotion picker: a column of four from the promotion square, queen first. Returns the cells, y down.
    func buildPicker(at square: Square, side pieceSide: Side, sprites: SpriteSet) -> [(rect: CGRect, kind: PieceKind)] {
        let q = geometry.q
        let kinds: [PieceKind] = [.queen, .rook, .bishop, .knight]
        let down = geometry.row(square) == 0
        let first = geometry.rect(square)
        let top = down ? first.minY : first.maxY - 4 * q
        let column = CGRect(x: first.minX, y: top, width: q, height: 4 * q)
        let layer = QuietLayer()
        layer.frame = CGRect(x: 0, y: 0, width: side, height: side)
        let backing = QuietLayer()
        backing.frame = up(column.insetBy(dx: -4, dy: -4))
        let bounds = CGRect(origin: .zero, size: backing.frame.size)
        for s in Depth.overlay(palette.appearance) {
            let plate = QuietLayer()
            plate.frame = bounds
            plate.shadowColor = Depth.ink(palette.appearance).cgColor()
            plate.shadowOpacity = Float(s.alpha)
            plate.shadowRadius = s.blur / 2
            plate.shadowOffset = .zero
            plate.shadowPath = CGPath(
                roundedRect: bounds.offsetBy(dx: 0, dy: -s.offsetY), cornerWidth: Metrics.cardRadius,
                cornerHeight: Metrics.cardRadius, transform: nil)
            backing.addSublayer(plate)
        }
        let face = QuietLayer()
        face.frame = bounds
        face.backgroundColor = Depth.overlayFill(palette.appearance).cgColor()
        face.cornerRadius = Metrics.cardRadius
        backing.addSublayer(face)
        layer.addSublayer(backing)
        var cells: [(CGRect, PieceKind)] = []
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        for (i, kind) in kinds.enumerated() {
            let index = down ? i : 3 - i
            let cell = CGRect(x: column.minX, y: column.minY + CGFloat(index) * q, width: q, height: q)
            cells.append((cell, kind))
            let sprite = sprites.piece(kind, PieceSide(pieceSide))
            let image = QuietLayer()
            image.contents = sprite.image
            image.contentsScale = scale
            image.bounds = CGRect(origin: .zero, size: sprite.size)
            image.anchorPoint = CGPoint(
                x: sprite.foot.x / sprite.size.width, y: (sprite.size.height - sprite.foot.y) / sprite.size.height)
            image.position = up(CGPoint(x: cell.midX, y: cell.midY))
            layer.addSublayer(image)
            let label = QuietText()
            label.string = String(kind.letter)
            label.font = font as CTFont
            label.fontSize = font.pointSize
            label.foregroundColor = palette.tokens.textFaint.cgColor()
            label.contentsScale = scale
            label.frame = up(CGRect(x: cell.minX + 6, y: cell.minY + 4, width: 14, height: 14))
            layer.addSublayer(label)
        }
        overlayLayer.addSublayer(layer)
        pickerLayer = layer
        return cells
    }

    private(set) var pickerLayer: QuietLayer?

    func releasePicker() -> QuietLayer? {
        defer { pickerLayer = nil }
        return pickerLayer
    }

    func removePicker() {
        pickerLayer?.removeFromSuperlayer()
        pickerLayer = nil
    }
}

extension PieceKind {
    var letter: Character {
        switch self {
        case .king: "K"
        case .queen: "Q"
        case .rook: "R"
        case .bishop: "B"
        case .knight: "N"
        case .pawn: "P"
        }
    }
}
