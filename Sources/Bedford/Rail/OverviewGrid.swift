import CoreGraphics

/// One container on a page: its label, its count and hint, and how many items it holds. A row group draws each item
/// as a line with buttons rather than a small board.
struct OverviewGroup: Hashable, Sendable {
    var title: String
    var count: Int
    var hint: String?
    var rows = false
    /// The figure beside the title when it counts something other than the tiles.
    var figure: String?
}

/// A page's containers as pure arithmetic. Each container spans the page; its tiles run in as many columns of at least
/// `leastBoard` points as fit, 28 apart, and every board is a whole number of squares. Containers stand 16 apart and
/// the page scrolls when they are taller than it.
struct OverviewGrid: Equatable, Sendable {
    enum Direction: Sendable { case left, right, up, down }

    static let leastBoard: CGFloat = 184
    static let columnGap: CGFloat = 28
    static let rowGap: CGFloat = 24
    static let containerGap: CGFloat = 16
    static let header: CGFloat = 44
    static let pad: CGFloat = 20
    static let lineHeight: CGFloat = 56

    let size: CGSize
    let groups: [OverviewGroup]
    let count: Int
    let columns: Int
    let square: Int
    private(set) var frames: [CGRect] = []
    private(set) var containers: [CGRect] = []
    private(set) var contentHeight: CGFloat = 0

    init(count: Int, in size: CGSize) {
        self.init(groups: count == 0 ? [] : [OverviewGroup(title: "", count: count)], in: size)
    }

    init(groups: [OverviewGroup], in size: CGSize) {
        self.size = size
        self.groups = groups
        count = groups.reduce(0) { $0 + $1.count }
        let inner = max(0, size.width - 2 * Self.pad)
        columns = max(1, Int((inner + Self.columnGap) / (Self.leastBoard + Self.columnGap)))
        let room = (inner - Self.columnGap * CGFloat(columns - 1)) / CGFloat(columns)
        square = max(1, Int((room / 8).rounded(.down)))
        let side = CGFloat(square * 8)
        let tile = side + RailMetrics.captionGap + RailMetrics.captionHeight
        var y: CGFloat = 0
        for group in groups {
            let top = y
            var inside = top + Self.header + (group.rows ? 8 : Self.pad)
            for index in 0..<group.count {
                if group.rows {
                    frames.append(CGRect(x: Self.pad, y: inside, width: inner, height: Self.lineHeight))
                    inside += Self.lineHeight
                } else {
                    let row = index / columns, column = index % columns
                    frames.append(CGRect(
                        x: Self.pad + CGFloat(column) * (side + Self.columnGap), y: inside + CGFloat(row) * (tile + Self.rowGap),
                        width: side, height: tile))
                }
            }
            let rows = group.rows ? 0 : max(1, (group.count + columns - 1) / columns)
            let body = group.rows ? CGFloat(group.count) * Self.lineHeight + 8 : CGFloat(rows) * tile + CGFloat(rows - 1) * Self.rowGap + Self.pad
            let height = Self.header + (group.rows ? 8 : Self.pad) + body
            containers.append(CGRect(x: 0, y: top, width: size.width, height: height))
            y = top + height + Self.containerGap
        }
        contentHeight = max(0, y - Self.containerGap)
    }

    var rows: Int { max(0, (count + columns - 1) / columns) }
    var boardSide: CGFloat { CGFloat(square * 8) }
    var tileHeight: CGFloat { boardSide + RailMetrics.captionGap + RailMetrics.captionHeight }
    var scrolls: Bool { contentHeight > size.height }
    var maxScroll: CGFloat { max(0, contentHeight - size.height) }

    func isRow(_ index: Int) -> Bool {
        var start = 0
        for group in groups {
            if index < start + group.count { return group.rows }
            start += group.count
        }
        return false
    }

    /// A tile's frame, board and caption together, counted from the top of the content.
    func frame(of index: Int) -> CGRect {
        frames.indices.contains(index) ? frames[index] : .zero
    }

    func board(of index: Int) -> CGRect {
        let tile = frame(of: index)
        return CGRect(x: tile.minX, y: tile.minY, width: boardSide, height: boardSide)
    }

    func index(at point: CGPoint) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }

    /// Where the target frame goes: along a line of tiles, or to the nearest tile in the line above or below, across
    /// containers. It stops at an edge and never wraps.
    func move(_ index: Int, _ direction: Direction) -> Int {
        guard count > 0 else { return 0 }
        let index = min(max(0, index), count - 1)
        let here = frame(of: index)
        let lines = Dictionary(grouping: frames.indices, by: { frames[$0].minY }).sorted { $0.key < $1.key }.map { $0.value.sorted() }
        guard let line = lines.firstIndex(where: { $0.contains(index) }) else { return index }
        switch direction {
        case .left:
            let row = lines[line]
            return row.firstIndex(of: index).flatMap { $0 > 0 ? row[$0 - 1] : nil } ?? index
        case .right:
            let row = lines[line]
            return row.firstIndex(of: index).flatMap { $0 + 1 < row.count ? row[$0 + 1] : nil } ?? index
        case .up, .down:
            let next = direction == .up ? line - 1 : line + 1
            guard lines.indices.contains(next) else { return index }
            return lines[next].min { abs(frames[$0].minX - here.minX) < abs(frames[$1].minX - here.minX) } ?? index
        }
    }
}
