import AppKit
import Design

/// The rows of the palette, drawn in one pass. The selected row takes the palette's selection fill, and matches show one
/// step brighter than the rest of a title.
final class PaletteRowsView: OverlayView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    var rows: [PaletteRow] = [] { didSet { needsDisplay = true } }
    var selection = 0 { didSet { if selection != oldValue { needsDisplay = true } } }
    var isFiltering = false
    var onChoose: ((Int) -> Void)?
    var onScroll: ((Int) -> Void)?
    private var wheel = WheelSteps()

    static func rowRect(_ index: Int, width: CGFloat) -> CGRect {
        let pitch = OverlayMetrics.paletteRowPadding * 2 + OverlayMetrics.paletteRowText + OverlayMetrics.paletteRowGap
        return CGRect(
            x: OverlayMetrics.paletteListInset, y: OverlayMetrics.paletteListInset + CGFloat(index) * pitch,
            width: width - 2 * OverlayMetrics.paletteListInset,
            height: OverlayMetrics.paletteRowPadding * 2 + OverlayMetrics.paletteRowText)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !rows.isEmpty else {
            ink.drawLine(
                "No commands match. Clear the field to see them all.", role: OverlayRoles.dim,
                in: Self.rowRect(0, width: bounds.width).insetBy(dx: OverlayMetrics.paletteInnerPadding - OverlayMetrics.paletteListInset, dy: 0))
            return
        }
        for (index, row) in rows.enumerated() {
            let rect = Self.rowRect(index, width: bounds.width)
            let selected = index == selection
            if selected {
                ink.ns(ink.selection).setFill()
                NSBezierPath(roundedRect: rect, xRadius: OverlayMetrics.rowRadius, yRadius: OverlayMetrics.rowRadius).fill()
            }
            var text = rect.insetBy(dx: OverlayMetrics.paletteInnerPadding - OverlayMetrics.paletteListInset, dy: 0)
            if let shortcut = row.entry.shortcut, !row.entry.isClosed {
                let written = NSAttributedString(
                    string: shortcut, attributes: ink.attributes(OverlayRoles.data, color: selected ? .text : .textDim))
                let size = written.size()
                ink.drawLine(
                    shortcut, role: OverlayRoles.data,
                    in: CGRect(x: text.maxX - ceil(size.width), y: rect.minY, width: ceil(size.width), height: rect.height),
                    color: selected ? .text : .textDim)
                text.size.width -= ceil(size.width) + OverlayMetrics.columnGap
            }
            let label = Self.label(row, selected: selected, filtering: isFiltering, ink: ink)
            let height = OverlayFonts.lineHeight(OverlayRoles.body)
            label.draw(
                with: CGRect(x: text.minX, y: rect.minY + ((rect.height - height) / 2).rounded(.down), width: max(0, text.width), height: height),
                options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
        }
    }

    static func label(_ row: PaletteRow, selected: Bool, filtering: Bool, ink: OverlayInk) -> NSAttributedString {
        func run(_ text: String, role: OverlayRole, hits: Set<Int>, base: ColorToken) -> NSAttributedString {
            let out = NSMutableAttributedString()
            for (offset, character) in text.enumerated() {
                let bright = selected || hits.contains(offset)
                out.append(
                    NSAttributedString(string: String(character), attributes: ink.attributes(role, color: bright ? .text : base)))
            }
            return out
        }
        let label = NSMutableAttributedString()
        if row.entry.isClosed {
            label.append(NSAttributedString(string: row.entry.title, attributes: ink.attributes(OverlayRoles.body, color: .textFaint)))
            label.append(NSAttributedString(string: "  ", attributes: ink.attributes(OverlayRoles.body)))
            label.append(NSAttributedString(string: row.entry.detail ?? "", attributes: ink.attributes(OverlayRoles.data, color: .textFaint)))
            return label
        }
        label.append(run(row.entry.title, role: OverlayRoles.body, hits: row.titleHits, base: filtering ? .textDim : .text))
        if let detail = row.entry.detail {
            label.append(NSAttributedString(string: "  ", attributes: ink.attributes(OverlayRoles.body)))
            label.append(run(detail, role: OverlayRoles.data, hits: row.detailHits, base: .textDim))
        }
        return label
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = rows.indices.first(where: { Self.rowRect($0, width: bounds.width).insetBy(dx: 0, dy: -OverlayMetrics.paletteRowGap / 2).contains(point) }) {
            onChoose?(index)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let steps = wheel.steps(for: event, pitch: Self.pitch)
        if steps != 0 { onScroll?(steps) }
    }

    override func accessibilityChildren() -> [Any]? { nil }
}

/// The command palette: a field, the commands from the model's table filtered as typed, each with its key. Return
/// runs the selected one and Escape closes.
final class PaletteCard: OverlayCardView, OverlayCard {
    let model: AppModel
    private(set) var list: PaletteList
    private let field = OverlayTextField(frame: .zero)
    private let rowsView = PaletteRowsView(frame: .zero)
    private let separator = QuietLayer()
    var onRun: ((CommandID) -> Void)?

    init(model: AppModel) {
        self.model = model
        list = PaletteList(entries: model.paletteEntries())
        super.init(frame: .zero)
        field.role = OverlayRoles.field
        field.hint = "Search commands"
        field.delegate = self
        field.setAccessibilityLabel("Search commands")
        rowsView.onChoose = { [weak self] index in
            guard let self else { return }
            list.select(list.scrollOffset + index)
            commit()
        }
        rowsView.onScroll = { [weak self] steps in
            self?.list.scroll(by: steps)
            self?.reload()
        }
        layer?.addSublayer(separator)
        addSubview(field)
        addSubview(rowsView)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Command palette")
        reload()
    }

    var openingFocus: NSView? { field }
    override var tabStops: [NSView] { [field] }

    override func inkDidChange() {
        field.ink = ink
        rowsView.ink = ink
        styleOutline()
    }

    private func styleOutline() {
        withoutActions {
            separator.backgroundColor = nil
            separator.borderWidth = OverlayMetrics.hairline
            separator.borderColor = ink.cg(.hairlineActive)
            separator.cornerRadius = OverlayMetrics.rowRadius
            separator.cornerCurve = .continuous
        }
    }

    func opened() {
        list = PaletteList(entries: model.paletteEntries())
        field.stringValue = ""
        reload()
    }

    func type(_ text: String) {
        field.stringValue = text
        list.query = text
        reload()
    }

    func commit() {
        guard let row = list.selected, !row.entry.isClosed else { return }
        onRun?(row.entry.id)
    }

    func move(_ delta: Int) {
        list.move(by: delta)
        reload()
    }

    func reload() {
        rowsView.isFiltering = !list.query.isEmpty
        rowsView.rows = Array(list.visible)
        rowsView.selection = list.selection - list.scrollOffset
        if bounds.width > 0 { place(in: superview?.bounds.size ?? bounds.size) }
        setAccessibilityValue(list.selected.map { "\($0.entry.title), \($0.entry.isClosed ? ($0.entry.detail ?? "") + ", " : "")\(list.rows.count) matches" } ?? "No matches")
    }

    static func height(rows: Int) -> CGFloat {
        let count = CGFloat(max(1, min(rows, OverlayMetrics.paletteMaxRows)))
        let pitch = OverlayMetrics.paletteRowPadding * 2 + OverlayMetrics.paletteRowText + OverlayMetrics.paletteRowGap
        let list = 2 * OverlayMetrics.paletteListInset + count * pitch - OverlayMetrics.paletteRowGap
        return OverlayMetrics.paletteInnerPadding + OverlayMetrics.paletteHeader + OverlayMetrics.paletteField + list
    }

    func place(in host: CGSize) {
        let width = max(0, min(OverlayMetrics.paletteMaxWidth, host.width - 2 * Metrics.inset))
        let height = Self.height(rows: list.visible.count)
        frame = CGRect(
            x: ((host.width - width) / 2).rounded(), y: (host.height * OverlayMetrics.paletteTop).rounded(), width: width,
            height: height)
        let pad = OverlayMetrics.paletteInnerPadding
        let header = CGRect(x: pad, y: pad, width: width - 2 * pad, height: OverlayMetrics.paletteHeader)
        let slot = CGRect(x: pad, y: header.maxY, width: width - 2 * pad, height: OverlayMetrics.paletteField)
        let line = OverlayFonts.lineHeight(OverlayRoles.field)
        let textInset = Metrics.padding
        field.frame = CGRect(
            x: slot.minX + textInset, y: slot.minY + ((slot.height - line) / 2).rounded(.down), width: slot.width - 2 * textInset,
            height: line)
        withoutActions { separator.frame = slot }
        styleOutline()
        rowsView.frame = CGRect(x: 0, y: slot.maxY, width: width, height: height - slot.maxY)
        drawn = [DrawnText(text: "Run a command", role: OverlayRoles.display, rect: header)]
        needsDisplay = true
    }
}

extension PaletteCard: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        list.query = field.stringValue
        reload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveBackward(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveForward(_:)): move(1)
        case #selector(NSResponder.insertNewline(_:)): commit()
        case #selector(NSResponder.cancelOperation(_:)): onClose?()
        default: return false
        }
        return true
    }
}
