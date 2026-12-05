import AppKit
import Board
import Design

/// A row of tiles, each a picture over its name, the chosen one ringed. Settings uses it for the board themes and the
/// app icons. The ring glides to a new choice, the arrows move it, and VoiceOver hears a radio group of the names.
final class TilePicker: CanvasControl {
    struct Tile {
        let name: String
        let picture: CALayer
    }

    let label: String
    let tiles: [Tile]
    let pictureSize: CGSize
    var selected = 0 { didSet { if selected != oldValue { placeRing(animated: true) } } }
    var onChoose: ((Int) -> Void)?
    var reduceMotion = false
    var ink = OverlayInk() { didSet { if ink != oldValue { plate.ink = ink } } }
    var names: [String] { tiles.map(\.name) }

    static let gap: CGFloat = 12
    static let inset: CGFloat = 8
    static let nameGap: CGFloat = 6

    static func height(picture: CGSize) -> CGFloat {
        inset + picture.height + nameGap + OverlayFonts.lineHeight(OverlayRoles.label) + inset
    }

    private let ring = CALayer()
    /// The names, drawn in a view above the ring's layer, which would cover anything drawn in this view's own pass.
    private let plate = OverlayTextPlate(frame: .zero)
    private(set) var nameItems: [DrawnText] = []

    init(label: String, tiles: [Tile], pictureSize: CGSize) {
        self.label = label
        self.tiles = tiles
        self.pictureSize = pictureSize
        super.init(frame: .zero)
        ringRadius = 12
        ring.cornerRadius = 10
        ring.cornerCurve = .continuous
        ring.borderWidth = 1.5
        ring.borderColor = Canvas.tokens.cg(.text)
        ring.backgroundColor = Canvas.tokens.cg(.surfaceRaised)
        layer?.addSublayer(ring)
        for tile in tiles { layer?.addSublayer(tile.picture) }
        addSubview(plate)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func tileFrame(_ index: Int) -> CGRect {
        let count = CGFloat(max(1, tiles.count))
        let width = ((bounds.width - (count - 1) * Self.gap) / count).rounded(.down)
        return CGRect(x: CGFloat(index) * (width + Self.gap), y: 0, width: width, height: bounds.height)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, tile) in tiles.enumerated() {
            let cell = tileFrame(index)
            tile.picture.frame = CGRect(
                x: (cell.midX - pictureSize.width / 2).rounded(), y: Self.inset, width: pictureSize.width,
                height: pictureSize.height)
        }
        CATransaction.commit()
        plate.frame = bounds
        placeRing(animated: false)
        placeNames()
    }

    private func placeRing(animated: Bool) {
        guard tiles.indices.contains(selected), bounds.width > 0 else { return }
        Canvas.glide(ring, to: tileFrame(selected), reduce: reduceMotion || !animated)
        placeNames()
    }

    private func placeNames() {
        let line = OverlayFonts.lineHeight(OverlayRoles.label)
        nameItems = tiles.enumerated().map { index, tile in
            let cell = tileFrame(index)
            let rect = CGRect(x: cell.minX, y: Self.inset + pictureSize.height + Self.nameGap, width: cell.width, height: line)
            let chosen = index == selected
            return DrawnText(
                text: tile.name, role: chosen ? OverlayRoles.label : OverlayRoles.labelDim, rect: rect,
                color: chosen ? .text : nil, alignment: .center)
        }
        plate.items = nameItems
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = tiles.indices.first(where: { tileFrame($0).contains(point) }) else { return }
        choose(index: index)
    }

    override func keyed(_ key: UInt16) -> Bool {
        switch key {
        case 123: choose(index: max(0, selected - 1))
        case 124: choose(index: min(tiles.count - 1, selected + 1))
        default: return false
        }
        return true
    }

    func choose(index: Int) {
        guard tiles.indices.contains(index), index != selected else { return }
        selected = index
        onChoose?(index)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioGroup }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityValue() -> Any? { tiles.indices.contains(selected) ? tiles[selected].name : nil }
    override func accessibilityChildren() -> [Any]? {
        tiles.enumerated().map { index, tile in
            let element = PressElement()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(tile.name)
            element.setAccessibilityValue(index == selected ? 1 : 0)
            element.setAccessibilityFrameInParentSpace(tileFrame(index))
            element.press = { [weak self] in self?.choose(index: index) }
            return element
        }
    }
}

extension TilePicker {
    /// The four app icons, each the picture the Dock would show.
    static func appIcons() -> TilePicker {
        let size = CGSize(width: 64, height: 64)
        let tiles = AppIconChoice.allCases.map { choice -> Tile in
            let picture = CALayer()
            picture.contentsGravity = .resizeAspect
            if let url = Bundle.module.url(forResource: choice.rawValue, withExtension: "png", subdirectory: "AppIcons"),
               let image = NSImage(contentsOf: url) {
                picture.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            return Tile(name: choice.title, picture: picture)
        }
        return TilePicker(label: "App icon", tiles: tiles, pictureSize: size)
    }

    /// The four board themes, each a corner of a board in its own matte and squares, with a light and a dark knight.
    static func boardThemes() -> TilePicker {
        let square: CGFloat = 16
        let matte = Matte.width * square
        let side = 4 * square + 2 * matte
        let tiles = BoardTheme.allCases.map { theme -> Tile in
            let colors = theme.colors
            let board = CALayer()
            board.backgroundColor = colors.matte.cgColor()
            board.cornerRadius = Matte.radius * square
            board.cornerCurve = .continuous
            board.masksToBounds = true
            let field = CALayer()
            field.frame = CGRect(x: matte, y: matte, width: 4 * square, height: 4 * square)
            field.isGeometryFlipped = true
            for file in 0..<4 {
                for row in 0..<4 {
                    let cell = CALayer()
                    cell.frame = CGRect(x: CGFloat(file) * square, y: CGFloat(row) * square, width: square, height: square)
                    cell.backgroundColor = ((file + row) % 2 == 0 ? colors.squareLight : colors.squareDark).cgColor()
                    field.addSublayer(cell)
                }
            }
            for (file, row, tone) in [(1, 2, colors.pieceLight), (2, 2, colors.pieceDark)] {
                let knight = CAShapeLayer()
                knight.frame = CGRect(x: CGFloat(file) * square, y: CGFloat(row) * square, width: square, height: square)
                var scale = CGAffineTransform(scaleX: square / 100, y: square / 100)
                knight.path = BedfordMark.knight.copy(using: &scale)
                knight.fillColor = tone.cgColor()
                field.addSublayer(knight)
            }
            board.addSublayer(field)
            return Tile(name: theme.name, picture: board)
        }
        return TilePicker(label: "Default board theme", tiles: tiles, pictureSize: CGSize(width: side, height: side))
    }
}
