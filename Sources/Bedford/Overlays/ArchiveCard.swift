import AppKit
import Design

/// The rows of the archive, drawn in one pass: the opponent, then the result, the color, the speed and the date.
final class ArchiveRowsView: OverlayView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    var rows: [ArchiveRow] = [] { didSet { needsDisplay = true } }
    var selection = 0 { didSet { if selection != oldValue { needsDisplay = true } } }
    var emptyWords = ""
    var onChoose: ((Int) -> Void)?
    var onScroll: ((Int) -> Void)?
    private var wheel = WheelSteps()

    static let lineGap: CGFloat = 2
    static var rowHeight: CGFloat {
        OverlayMetrics.paletteRowPadding * 2 + OverlayFonts.lineHeight(OverlayRoles.body) + lineGap
            + OverlayFonts.lineHeight(OverlayRoles.data)
    }
    static var pitch: CGFloat { rowHeight + OverlayMetrics.paletteRowGap }

    static func rowRect(_ index: Int, width: CGFloat) -> CGRect {
        CGRect(
            x: OverlayMetrics.paletteListInset, y: OverlayMetrics.paletteListInset + CGFloat(index) * pitch,
            width: width - 2 * OverlayMetrics.paletteListInset, height: rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset = OverlayMetrics.paletteInnerPadding - OverlayMetrics.paletteListInset
        guard !rows.isEmpty else {
            ink.drawLine(emptyWords, role: OverlayRoles.dim, in: Self.rowRect(0, width: bounds.width).insetBy(dx: inset, dy: 0))
            return
        }
        let nameHeight = OverlayFonts.lineHeight(OverlayRoles.body)
        for (index, row) in rows.enumerated() {
            let rect = Self.rowRect(index, width: bounds.width)
            let selected = index == selection
            if selected {
                ink.ns(ink.selection).setFill()
                NSBezierPath(roundedRect: rect, xRadius: OverlayMetrics.rowRadius, yRadius: OverlayMetrics.rowRadius).fill()
            }
            let text = rect.insetBy(dx: inset, dy: OverlayMetrics.paletteRowPadding)
            ink.drawLine(
                row.opponent, role: OverlayRoles.body, in: CGRect(x: text.minX, y: text.minY, width: text.width, height: nameHeight))
            ink.drawLine(
                row.detail, role: OverlayRoles.data,
                in: CGRect(
                    x: text.minX, y: text.minY + nameHeight + Self.lineGap, width: text.width,
                    height: OverlayFonts.lineHeight(OverlayRoles.data)),
                color: selected ? .text : .textDim)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let half = OverlayMetrics.paletteRowGap / 2
        if let index = rows.indices.first(where: { Self.rowRect($0, width: bounds.width).insetBy(dx: 0, dy: -half).contains(point) }) {
            onChoose?(index)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let steps = wheel.steps(for: event, pitch: Self.pitch)
        if steps != 0 { onScroll?(steps) }
    }

    override func accessibilityChildren() -> [Any]? { nil }
}

/// Find a game: a field and the finished games of the account, newest first. Return opens the selected one in Review
/// through the lock, and Escape closes.
final class ArchiveCard: OverlayCardView, OverlayCard {
    let model: AppModel
    private(set) var list: ArchiveList
    private let field = OverlayTextField(frame: .zero)
    private let rowsView = ArchiveRowsView(frame: .zero)
    private let outline = QuietLayer()
    private var watch: ModelWatch?
    var onOpen: ((String) -> Void)?

    static let maxRows = 8

    init(model: AppModel) {
        self.model = model
        list = ArchiveList(rows: model.archive.rows, visibleRows: Self.maxRows)
        super.init(frame: .zero)
        field.role = OverlayRoles.field
        field.hint = "A name, or won, lost, drew, white, black"
        field.delegate = self
        field.setAccessibilityLabel("Search finished games")
        rowsView.onChoose = { [weak self] index in
            guard let self else { return }
            list.select(list.scrollOffset + index)
            commit()
        }
        rowsView.onScroll = { [weak self] steps in
            self?.list.scroll(by: steps)
            self?.reload()
        }
        layer?.addSublayer(outline)
        addSubview(field)
        addSubview(rowsView)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Find a game")
        watch = ModelWatch(read: { [model] in _ = model.archive.rows }, onChange: { [weak self] in self?.rowsChanged() })
        reload()
    }

    isolated deinit { watch?.stop() }

    var openingFocus: NSView? { field }
    override var tabStops: [NSView] { [field] }

    override func inkDidChange() {
        field.ink = ink
        rowsView.ink = ink
        styleOutline()
    }

    private func styleOutline() {
        withoutActions {
            outline.backgroundColor = nil
            outline.borderWidth = OverlayMetrics.hairline
            outline.borderColor = ink.cg(.hairlineActive)
            outline.cornerRadius = OverlayMetrics.rowRadius
            outline.cornerCurve = .continuous
        }
    }

    private func rowsChanged() {
        list.replace(model.archive.rows)
        reload()
    }

    func opened() {
        list = ArchiveList(rows: model.archive.rows, visibleRows: Self.maxRows)
        field.stringValue = ""
        reload()
    }

    func type(_ text: String) {
        field.stringValue = text
        list.query = text
        reload()
    }

    func commit() {
        guard let row = list.selected else { return }
        onOpen?(row.id)
    }

    func move(_ delta: Int) {
        list.move(by: delta)
        reload()
    }

    var countWords: String {
        let total = list.all.count
        if list.query.trimmingCharacters(in: .whitespaces).isEmpty { return total == 1 ? "1 game" : "\(total) games" }
        return "\(list.rows.count) of \(total)"
    }

    func reload() {
        rowsView.emptyWords = list.all.isEmpty ? "No finished games yet." : "No games match. Clear the field to see them all."
        if bounds.width > 0 { place(in: superview?.bounds.size ?? bounds.size) } else { fillRows() }
        setAccessibilityValue(
            list.selected.map { "\($0.spoken). \(list.selection + 1) of \(list.rows.count)" } ?? rowsView.emptyWords)
    }

    private func fillRows() {
        rowsView.rows = Array(list.visible)
        rowsView.selection = list.selection - list.scrollOffset
    }

    /// How many rows a host this tall can hold under the card's top edge.
    static func rowsThatFit(_ hostHeight: CGFloat) -> Int {
        let room = hostHeight * (1 - OverlayMetrics.paletteTop) - Metrics.inset - height(rows: 0)
        return max(1, min(maxRows, Int(room / ArchiveRowsView.pitch)))
    }

    static func height(rows: Int) -> CGFloat {
        let count = CGFloat(min(rows, maxRows))
        let rowsHeight = 2 * OverlayMetrics.paletteListInset + count * ArchiveRowsView.pitch - OverlayMetrics.paletteRowGap
        return OverlayMetrics.paletteInnerPadding + OverlayMetrics.paletteHeader + OverlayMetrics.paletteField + rowsHeight
    }

    func place(in host: CGSize) {
        let width = max(0, min(OverlayMetrics.paletteMaxWidth, host.width - 2 * Metrics.inset))
        list.show(Self.rowsThatFit(host.height))
        fillRows()
        let height = Self.height(rows: max(1, list.visible.count))
        frame = CGRect(
            x: ((host.width - width) / 2).rounded(), y: (host.height * OverlayMetrics.paletteTop).rounded(), width: width,
            height: height)
        let pad = OverlayMetrics.paletteInnerPadding
        let header = CGRect(x: pad, y: pad, width: width - 2 * pad, height: OverlayMetrics.paletteHeader)
        let slot = CGRect(x: pad, y: header.maxY, width: width - 2 * pad, height: OverlayMetrics.paletteField)
        let line = OverlayFonts.lineHeight(OverlayRoles.field)
        field.frame = CGRect(
            x: slot.minX + Metrics.padding, y: slot.minY + ((slot.height - line) / 2).rounded(.down),
            width: slot.width - 2 * Metrics.padding, height: line)
        withoutActions { outline.frame = slot }
        styleOutline()
        rowsView.frame = CGRect(x: 0, y: slot.maxY, width: width, height: height - slot.maxY)
        drawn = [
            DrawnText(text: "Find a game", role: OverlayRoles.display, rect: header),
            DrawnText(text: countWords, role: OverlayRoles.dataDim, rect: header, alignment: .right),
        ]
        needsDisplay = true
    }
}

extension ArchiveCard: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        list.query = field.stringValue
        reload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveBackward(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveForward(_:)): move(1)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): move(-list.visibleRows)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): move(list.visibleRows)
        case #selector(NSResponder.insertNewline(_:)): commit()
        case #selector(NSResponder.cancelOperation(_:)): onClose?()
        default: return false
        }
        return true
    }
}
