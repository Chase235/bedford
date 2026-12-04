import Foundation

/// One line of the palette: a command from the model's table, with the extra words a row can carry.
struct PaletteEntry: Equatable, Sendable {
    var id: CommandID
    var title: String
    var detail: String?
    var shortcut: String?
    /// A command the lock keeps closed. It shows only for a typed query, dimmed, and Return does nothing.
    var isClosed = false

    var searchText: String { isClosed ? title : detail.map { "\(title) \($0)" } ?? title }
}

struct PaletteRow: Equatable, Sendable {
    var entry: PaletteEntry
    var titleHits: Set<Int>
    var detailHits: Set<Int>
}

/// The palette's rows for a query and the selection among them. A title that starts with the query comes first, then a
/// word that starts with it, then any run of it, then its letters in order. Ties keep the table's order.
struct PaletteList: Equatable, Sendable {
    private(set) var entries: [PaletteEntry]
    private(set) var rows: [PaletteRow] = []
    private(set) var selection = 0
    private(set) var scrollOffset = 0
    let visibleRows: Int

    var query = "" {
        didSet { if query != oldValue { rank() } }
    }

    init(entries: [PaletteEntry], visibleRows: Int = OverlayMetrics.paletteMaxRows) {
        self.entries = entries
        self.visibleRows = max(1, visibleRows)
        rank()
    }

    var visible: ArraySlice<PaletteRow> { rows[scrollOffset..<min(rows.count, scrollOffset + visibleRows)] }
    var selected: PaletteRow? { rows.indices.contains(selection) ? rows[selection] : nil }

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

    private mutating func rank() {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else {
            rows = entries.filter { !$0.isClosed }.map { PaletteRow(entry: $0, titleHits: [], detailHits: []) }
            selection = 0
            scrollOffset = 0
            return
        }
        var scored: [(rank: Int, order: Int, row: PaletteRow)] = []
        for (order, entry) in entries.enumerated() {
            guard let found = Self.match(needle, in: entry.searchText.lowercased()) else { continue }
            let titleLength = entry.title.count
            let row = PaletteRow(
                entry: entry, titleHits: Set(found.positions.filter { $0 < titleLength }),
                detailHits: Set(found.positions.filter { $0 > titleLength }.map { $0 - titleLength - 1 }))
            scored.append((found.rank, order, row))
        }
        scored.sort { ($0.rank, $0.order) < ($1.rank, $1.order) }
        rows = scored.map(\.row)
        selection = 0
        scrollOffset = 0
    }

    static func match(_ needle: String, in text: String) -> (rank: Int, positions: [Int])? {
        let hay = Array(text), want = Array(needle)
        guard !want.isEmpty, want.count <= hay.count else { return nil }
        func run(at start: Int) -> [Int]? {
            guard start + want.count <= hay.count, Array(hay[start..<start + want.count]) == want else { return nil }
            return Array(start..<start + want.count)
        }
        if let positions = run(at: 0) { return (0, positions) }
        for start in hay.indices where start > 0 && hay[start - 1] == " " {
            if let positions = run(at: start) { return (1, positions) }
        }
        for start in hay.indices {
            if let positions = run(at: start) { return (2, positions) }
        }
        var positions: [Int] = []
        var cursor = hay.startIndex
        for letter in want {
            guard let found = hay[cursor...].firstIndex(of: letter) else { return nil }
            positions.append(found)
            cursor = found + 1
        }
        return (3, positions)
    }
}

extension AppModel {
    /// The commands the palette lists: those that can run now, except the palette itself. An open-game command names
    /// the opponent it opens.
    func paletteEntries() -> [PaletteEntry] {
        let shortcutRows = self.shortcutRows
        return commands.compactMap { command in
            guard command.id != .palette else { return nil }
            if !command.isAvailable {
                guard let words = lockClosedWords(command.id) else { return nil }
                return PaletteEntry(id: command.id, title: command.title, detail: words, shortcut: nil, isClosed: true)
            }
            var detail: String?
            if let number = command.id.rowNumber, shortcutRows.indices.contains(number - 1) {
                detail = shortcutRows[number - 1].opponent
            }
            return PaletteEntry(id: command.id, title: command.title, detail: detail, shortcut: command.shortcut?.display)
        }
    }
}
