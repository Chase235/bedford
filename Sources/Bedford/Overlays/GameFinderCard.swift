import AppKit
import Design

/// One library game as the finder lists it: the players, then the year and the event.
struct GameFinderEntry: Equatable, Sendable {
    var id: String
    var title: String
    var detail: String
    /// The full names, the event, the place and the year, folded for matching.
    var search: String

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// The finder's rows for a query and the selection among them. A row stays when every word typed is in its names,
/// event, place or year. Rows are never ranked: they keep the library's order, so nothing moves but what leaves.
struct GameFinderList: Equatable, Sendable {
    let entries: [GameFinderEntry]
    private(set) var rows: [GameFinderEntry]
    private(set) var selection = 0
    private(set) var scrollOffset = 0
    let visibleRows: Int

    var query = "" {
        didSet { if query != oldValue { filter() } }
    }

    init(entries: [GameFinderEntry], visibleRows: Int = OverlayMetrics.paletteMaxRows) {
        self.entries = entries
        rows = entries
        self.visibleRows = max(1, visibleRows)
    }

    var visible: ArraySlice<GameFinderEntry> { rows[scrollOffset..<min(rows.count, scrollOffset + visibleRows)] }
    var selected: GameFinderEntry? { rows.indices.contains(selection) ? rows[selection] : nil }

    mutating func move(by delta: Int) {
        guard !rows.isEmpty else { return }
        select(((selection + delta) % rows.count + rows.count) % rows.count)
    }

    mutating func select(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        selection = index
        if index < scrollOffset { scrollOffset = index }
        if index >= scrollOffset + visibleRows { scrollOffset = index - visibleRows + 1 }
    }

    /// Moves the window of rows. The selection moves only as far as it must to stay in view.
    mutating func scroll(by delta: Int) {
        scrollOffset = max(0, min(max(0, rows.count - visibleRows), scrollOffset + delta))
        select(max(scrollOffset, min(scrollOffset + visibleRows - 1, selection)))
    }

    private mutating func filter() {
        let words = GameFinderEntry.fold(query).split(separator: " ").map(String.init)
        rows = words.isEmpty ? entries : entries.filter { entry in words.allSatisfy(entry.search.contains) }
        selection = 0
        scrollOffset = 0
    }
}

extension AppModel {
    /// The whole library for the finder, in the library's order. Names and dates only: no position is read here.
    func finderEntries() -> [GameFinderEntry] {
        let tags = Dictionary(uniqueKeysWithValues: (libraryGames?.games ?? []).map { ($0.id, $0.tags) })
        return library.map { row in
            let held = tags[row.id] ?? [:]
            let year = row.year.map(String.init) ?? "Undated"
            let event = held["Event"].flatMap { $0 == "?" || $0.isEmpty ? nil : $0 }
            let words = [row.title, held["Event"], held["Site"], row.year.map(String.init)].compactMap { $0 }
            return GameFinderEntry(
                id: row.id, title: RailBuilder.surnames(row.title), detail: [year, event].compactMap { $0 }.joined(separator: " · "),
                search: GameFinderEntry.fold(words.joined(separator: " ")))
        }
    }
}

/// The finder's rows, drawn in one pass as the palette draws its own.
final class GameFinderRowsView: OverlayView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    var rows: [GameFinderEntry] = [] { didSet { needsDisplay = true } }
    var selection = 0 { didSet { if selection != oldValue { needsDisplay = true } } }
    var onChoose: ((Int) -> Void)?
    var onScroll: ((Int) -> Void)?
    private var wheel = WheelSteps()

    static let emptyWords = "No games match. Clear the field to see them all."

    override func draw(_ dirtyRect: NSRect) {
        let inset = OverlayMetrics.paletteInnerPadding - OverlayMetrics.paletteListInset
        guard !rows.isEmpty else {
            ink.drawLine(
                Self.emptyWords, role: OverlayRoles.dim,
                in: PaletteRowsView.rowRect(0, width: bounds.width).insetBy(dx: inset, dy: 0))
            return
        }
        for (index, row) in rows.enumerated() {
            let rect = PaletteRowsView.rowRect(index, width: bounds.width)
            let selected = index == selection
            if selected {
                ink.ns(ink.selection).setFill()
                NSBezierPath(roundedRect: rect, xRadius: OverlayMetrics.rowRadius, yRadius: OverlayMetrics.rowRadius).fill()
            }
            let text = rect.insetBy(dx: inset, dy: 0)
            let label = NSMutableAttributedString(string: row.title, attributes: ink.attributes(OverlayRoles.body, color: .text))
            label.append(NSAttributedString(string: "  ", attributes: ink.attributes(OverlayRoles.body)))
            label.append(NSAttributedString(
                string: row.detail, attributes: ink.attributes(OverlayRoles.data, color: selected ? .text : .textDim)))
            let height = OverlayFonts.lineHeight(OverlayRoles.body)
            label.draw(
                with: CGRect(x: text.minX, y: rect.minY + ((rect.height - height) / 2).rounded(.down), width: max(0, text.width), height: height),
                options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = rows.indices.first(where: {
            PaletteRowsView.rowRect($0, width: bounds.width).insetBy(dx: 0, dy: -OverlayMetrics.paletteRowGap / 2).contains(point)
        }) {
            onChoose?(index)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let steps = wheel.steps(for: event, pitch: PaletteRowsView.pitch)
        if steps != 0 { onScroll?(steps) }
    }

    override func accessibilityChildren() -> [Any]? { nil }
}

/// Find a classic game: one field over the whole library, filtered as typed. Return opens the selected game through
/// the viewing permit, and Escape closes.
final class GameFinderCard: OverlayCardView, OverlayCard {
    let model: AppModel
    private(set) var list: GameFinderList
    private let field = OverlayTextField(frame: .zero)
    private let rowsView = GameFinderRowsView(frame: .zero)
    private let separator = QuietLayer()
    var onOpenGame: ((String) -> Void)?

    static let title = "Find a classic game"
    static let hint = "Search by player, event or year"

    init(model: AppModel) {
        self.model = model
        list = GameFinderList(entries: model.finderEntries())
        super.init(frame: .zero)
        field.role = OverlayRoles.field
        field.hint = Self.hint
        field.delegate = self
        field.setAccessibilityLabel(Self.hint)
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
        setAccessibilityLabel(Self.title)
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

    /// The rows are read once, here. The list holds them until the card closes.
    func opened() {
        list = GameFinderList(entries: model.finderEntries())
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
        onOpenGame?(row.id)
    }

    func move(_ delta: Int) {
        list.move(by: delta)
        reload()
    }

    func reload() {
        rowsView.rows = Array(list.visible)
        rowsView.selection = list.selection - list.scrollOffset
        if bounds.width > 0 { place(in: superview?.bounds.size ?? bounds.size) }
        let count = list.rows.count == 1 ? "1 game" : "\(list.rows.count) games"
        setAccessibilityValue(list.selected.map { "\($0.title), \($0.detail), \(count)" } ?? "No games match")
    }

    func place(in host: CGSize) {
        let width = max(0, min(OverlayMetrics.paletteMaxWidth, host.width - 2 * Metrics.inset))
        let height = PaletteCard.height(rows: list.visible.count)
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
        drawn = [DrawnText(text: Self.title, role: OverlayRoles.display, rect: header)]
        needsDisplay = true
    }
}

extension GameFinderCard: NSTextFieldDelegate {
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
