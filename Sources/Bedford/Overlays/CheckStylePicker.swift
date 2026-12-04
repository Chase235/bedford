import AppKit
import Board
import Design
import QuartzCore
import Rules

/// Settings' check and mate row: the three styles down the left and a small board on the right that plays a bishop's
/// check in the style under the pointer, or in the chosen one when it is picked.
final class CheckStylePicker: CanvasControl {
    var style: CheckStyle = .line { didSet { if style != oldValue { place(animated: true) } } }
    var onChoose: ((CheckStyle) -> Void)?
    var reduceMotion = false {
        didSet {
            board.reduceMotionOverride = reduceMotion
            matte.reduceMotion = reduceMotion
        }
    }
    var pieceSet: PieceSet = .bedford { didSet { board.pieceSet = pieceSet } }
    var theme: BoardTheme = .green {
        didSet {
            board.theme = theme
            matte.theme = theme
        }
    }
    static let height: CGFloat = 152
    static let rowHeight: CGFloat = 36
    static let rowGap: CGFloat = 4

    private let outline = QuietLayer()
    private let plate = QuietLayer()
    private let hoverPlate = QuietLayer()
    private var titles: [TextLayer] = []
    private let host = PreviewHost()
    private let matte = CoordinatesView(frame: .zero)
    private let board = BoardView(model: CheckStylePicker.before)
    private var hovered: CheckStyle?
    private var replay: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let ink = OverlayInk()
        ringRadius = OverlayMetrics.rowRadius
        outline.cornerRadius = OverlayMetrics.rowRadius
        outline.cornerCurve = .continuous
        outline.borderWidth = OverlayMetrics.hairline
        outline.borderColor = ink.ns(.hairline).cgColor
        plate.cornerRadius = OverlayMetrics.rowRadius - 2
        plate.cornerCurve = .continuous
        plate.backgroundColor = ink.ns(ink.selection).cgColor
        hoverPlate.cornerRadius = OverlayMetrics.rowRadius - 2
        hoverPlate.cornerCurve = .continuous
        hoverPlate.backgroundColor = ink.ns(ink.selection).withAlphaComponent(0.45).cgColor
        hoverPlate.isHidden = true
        layer?.addSublayer(outline)
        layer?.addSublayer(hoverPlate)
        layer?.addSublayer(plate)
        for _ in CheckStyle.allCases {
            let title = TextLayer()
            layer?.addSublayer(title)
            titles.append(title)
        }
        matte.showsLabels = false
        board.soundMuted = true
        board.onCheckMark = { [weak matte] mark in matte?.mark(mark) }
        host.addSubview(matte)
        host.addSubview(board)
        addSubview(host)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        toolTip = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The preview needs room beside the list; a narrow card keeps only the list.
    private var showsPreview: Bool { bounds.width >= 300 }

    private var listFrame: CGRect {
        let width = showsPreview ? bounds.width - Self.height - 20 : bounds.width
        let count = CGFloat(CheckStyle.allCases.count)
        let height = count * Self.rowHeight + (count - 1) * Self.rowGap + 4
        return CGRect(x: 0, y: max(0, ((bounds.height - height) / 2).rounded()), width: width, height: height)
    }

    private func rowFrame(_ index: Int) -> CGRect {
        let list = listFrame
        return CGRect(x: 2, y: list.minY + 2 + CGFloat(index) * (Self.rowHeight + Self.rowGap), width: list.width - 4, height: Self.rowHeight)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.isHidden = !showsPreview
        outline.frame = listFrame
        let side = min(Self.height, bounds.height)
        let q = (side / 9).rounded(.down)
        let half = (q / 2).rounded(.down)
        let module = 8 * q + 2 * half
        host.frame = CGRect(x: bounds.width - module, y: ((bounds.height - module) / 2).rounded(), width: module, height: module)
        matte.frame = host.bounds
        matte.square = Int(q)
        board.frame = CGRect(x: half, y: half, width: 8 * q, height: 8 * q)
        CATransaction.commit()
        place(animated: false)
    }

    private func place(animated: Bool) {
        let tokens = Canvas.tokens
        for (index, option) in CheckStyle.allCases.enumerated() {
            let frame = rowFrame(index)
            let on = option == style || option == hovered
            titles[index].set(Self.title(option), font: OverlayFonts.font(OverlayRoles.body), color: tokens.cg(on ? .text : .textDim), scale: window?.backingScaleFactor ?? 2)
            titles[index].place(x: frame.minX + 12, centerY: frame.midY, width: frame.width - 24)
        }
        if let index = CheckStyle.allCases.firstIndex(of: style) {
            Canvas.glide(plate, to: rowFrame(index), reduce: reduceMotion || !animated)
        }
        if let hovered, hovered != style, let index = CheckStyle.allCases.firstIndex(of: hovered) {
            hoverPlate.isHidden = false
            Canvas.glide(hoverPlate, to: rowFrame(index), reduce: reduceMotion || !animated)
        } else {
            hoverPlate.isHidden = true
        }
    }

    static func title(_ style: CheckStyle) -> String {
        switch style {
        case .line: "The line"
        case .matte: "The matte"
        case .squares: "Two squares"
        }
    }

    // The preview: a bishop gives check from b5, the king on e8.

    static let before: BoardModel = {
        let position = Position(fen: "r3k2r/pp3ppp/8/8/8/8/PP3PPP/R3KB1R w KQkq - 0 1") ?? .start
        return BoardModel(position: position, orientation: .white)
    }()

    static let after: BoardModel = {
        let start = before.position
        guard let move = start.move(san: "Bb5+"), let position = start.applying(move) else { return before }
        return BoardModel(position: position, orientation: .white, lastMove: move, checkSquare: Square(file: 4, rank: 7))
    }()

    /// Plays the check once in a style: the bishop sets back on f1, then crosses to b5.
    func preview(_ shown: CheckStyle) {
        replay?.cancel()
        board.checkStyle = shown
        matte.mark(.clear)
        board.setModel(Self.before, animated: false)
        let work = DispatchWorkItem { [weak self] in self?.board.setModel(Self.after, animated: true) }
        replay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    // Pointer and keys

    private func option(at point: CGPoint) -> CheckStyle? {
        CheckStyle.allCases.indices.first { rowFrame($0).contains(point) }.map { CheckStyle.allCases[$0] }
    }

    override func mouseMoved(with event: NSEvent) {
        let over = option(at: convert(event.locationInWindow, from: nil))
        guard over != hovered else { return }
        hovered = over
        place(animated: true)
        if let over { preview(over) }
    }

    override func mouseExited(with event: NSEvent) {
        guard hovered != nil else { return }
        hovered = nil
        place(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let chosen = option(at: point) { choose(chosen) } else if host.frame.contains(point) { preview(hovered ?? style) }
    }

    override func keyed(_ key: UInt16) -> Bool {
        let all = CheckStyle.allCases
        guard let index = all.firstIndex(of: style) else { return false }
        switch key {
        case 126, 123: choose(all[max(0, index - 1)])
        case 125, 124: choose(all[min(all.count - 1, index + 1)])
        default: return false
        }
        return true
    }

    private func choose(_ chosen: CheckStyle) {
        if chosen != style {
            style = chosen
            onChoose?(chosen)
        }
        preview(chosen)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioGroup }
    override func accessibilityLabel() -> String? { "Check and mate indicator" }
    override func accessibilityValue() -> Any? { Self.title(style) }
    override func accessibilityChildren() -> [Any]? {
        CheckStyle.allCases.enumerated().map { index, option in
            let element = PressElement()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(Self.title(option))
            element.setAccessibilityValue(option == style ? 1 : 0)
            element.setAccessibilityFrameInParentSpace(rowFrame(index))
            element.press = { [weak self] in self?.choose(option) }
            return element
        }
    }
}

/// Holds the preview board. It takes no clicks and says nothing to VoiceOver, since the list beside it says it all.
private final class PreviewHost: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}
