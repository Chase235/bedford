import CoreGraphics
import Design

/// Sizes of the record. Design has none for it, so each is named here from the grid values it follows.
enum RecordMetrics {
    static let rowHeight: CGFloat = Metrics.padding + 4
    static let numberWidth: CGFloat = Metrics.padding + 8
    static let listInset: CGFloat = Metrics.padding - 2
    static let bandInset: CGFloat = 2
    static let bandRadius: CGFloat = 6
    /// A panel at its narrowest gives its foot less side padding, so Draw, Take back and Resign stay on one line.
    static func footPad(width: CGFloat) -> CGFloat { width < CGFloat(Metrics.panelFloor + 2 * Int(Metrics.padding)) ? Metrics.gap + 4 : Metrics.padding }
    static let buttonHeight: CGFloat = 28
    static let buttonGap: CGFloat = 2
    /// The space each side of a word in the foot's actions, small enough that three fit the narrowest panel.
    static let footButtonInset: CGFloat = 4
    static let sliderHeight: CGFloat = 28
    static let evaluationLineCount = 3
    /// A move's column stops here in a wide container, so White's move and Black's read as one pair.
    static let moveColumn: CGFloat = 112
}

/// Where each move of the list sits for a given width. Two columns to a move, after the move number. The current move
/// is the one half-move whose ply matches, and it takes the band. Beta moves get one label row above the first of them.
struct MoveListLayout: Equatable {
    struct Cell: Equatable {
        var ply: Int
        var text: String
        var rect: CGRect
    }

    /// What one row of the drawn list holds.
    enum Line: Equatable {
        case moves(MoveRow)
        case label
    }

    static let label = "Beta"

    var width: CGFloat
    let rows: [MoveRow]
    var currentPly: Int
    /// Moves from this ply on were tried on the board and never played, so they are drawn faint.
    var triedFromPly: Int
    private(set) var lines: [Line]

    init(rows: [MoveRow], width: CGFloat, currentPly: Int, triedFromPly: Int = .max) {
        self.width = width
        self.rows = rows
        self.currentPly = currentPly
        self.triedFromPly = triedFromPly
        lines = Self.lines(rows, triedFromPly: triedFromPly)
    }

    private static func lines(_ rows: [MoveRow], triedFromPly: Int) -> [Line] {
        var out: [Line] = []
        var labelled = false
        for row in rows {
            let whiteTried = row.whitePly.map { $0 >= triedFromPly } ?? false
            let blackTried = row.blackPly.map { $0 >= triedFromPly } ?? false
            if labelled || !(whiteTried || blackTried) {
                out.append(.moves(row))
            } else if whiteTried {
                out += [.label, .moves(row)]
            } else {
                var real = row
                real.black = nil
                real.blackPly = nil
                var beta = row
                beta.white = nil
                beta.whitePly = nil
                out += [.moves(real), .label, .moves(beta)]
            }
            labelled = labelled || whiteTried || blackTried
        }
        return out
    }

    func isTried(_ ply: Int?) -> Bool { (ply ?? 0) >= triedFromPly }

    var rowHeight: CGFloat { RecordMetrics.rowHeight }
    var contentHeight: CGFloat { CGFloat(lines.count) * rowHeight }

    /// The index of the label row, or nil when no move is tried.
    var labelIndex: Int? { lines.firstIndex(of: .label) }

    /// The row of moves at a line index, or nil for the label.
    func row(_ index: Int) -> MoveRow? {
        guard lines.indices.contains(index), case .moves(let row) = lines[index] else { return nil }
        return row
    }

    /// The lines a vertical span touches, clamped to the list.
    func visibleRange(minY: CGFloat, maxY: CGFloat) -> ClosedRange<Int>? {
        guard rowHeight > 0 else { return nil }
        let first = max(0, Int(minY / rowHeight))
        let last = min(lines.count - 1, Int(maxY / rowHeight))
        return first <= last ? first...last : nil
    }

    private var cellWidth: CGFloat {
        min(RecordMetrics.moveColumn, max(0, ((width - 2 * RecordMetrics.listInset - RecordMetrics.numberWidth) / 2).rounded(.down)))
    }

    func rowRect(_ index: Int) -> CGRect {
        CGRect(x: 0, y: CGFloat(index) * rowHeight, width: width, height: rowHeight)
    }

    func numberRect(_ index: Int) -> CGRect {
        CGRect(x: RecordMetrics.listInset, y: CGFloat(index) * rowHeight, width: RecordMetrics.numberWidth, height: rowHeight)
    }

    /// The label starts where the move numbers start and may run past their column.
    func labelRect(_ index: Int) -> CGRect {
        CGRect(
            x: RecordMetrics.listInset, y: CGFloat(index) * rowHeight, width: max(0, width - 2 * RecordMetrics.listInset),
            height: rowHeight)
    }

    func whiteRect(_ index: Int) -> CGRect {
        CGRect(
            x: RecordMetrics.listInset + RecordMetrics.numberWidth, y: CGFloat(index) * rowHeight, width: cellWidth,
            height: rowHeight)
    }

    func blackRect(_ index: Int) -> CGRect {
        whiteRect(index).offsetBy(dx: cellWidth, dy: 0)
    }

    /// Every half-move that exists, in order.
    var cells: [Cell] {
        lines.enumerated().flatMap { index, line -> [Cell] in
            guard case .moves(let row) = line else { return [] }
            var out: [Cell] = []
            if let ply = row.whitePly, let text = row.white { out.append(Cell(ply: ply, text: text, rect: whiteRect(index))) }
            if let ply = row.blackPly, let text = row.black { out.append(Cell(ply: ply, text: text, rect: blackRect(index))) }
            return out
        }
    }

    /// The raised band under the current move, or nil at the start of the game.
    var band: CGRect? {
        guard currentPly > 0, let cell = cells.first(where: { $0.ply == currentPly }) else { return nil }
        return cell.rect.insetBy(dx: RecordMetrics.bandInset, dy: RecordMetrics.bandInset)
    }

    /// The ply under a point in the list's own coordinates, for a click. The label row holds none.
    func ply(at point: CGPoint) -> Int? {
        guard point.y >= 0, rowHeight > 0 else { return nil }
        let index = Int(point.y / rowHeight)
        guard let row = row(index) else { return nil }
        if whiteRect(index).contains(point), let ply = row.whitePly, row.white != nil { return ply }
        if blackRect(index).contains(point), let ply = row.blackPly, row.black != nil { return ply }
        return nil
    }

    /// The row a ply sits in.
    func rowIndex(ofPly ply: Int) -> Int? {
        lines.firstIndex { line in
            guard case .moves(let row) = line else { return false }
            return (row.whitePly == ply && row.white != nil) || (row.blackPly == ply && row.black != nil)
        }
    }

    /// The scroll offset that puts the current move in view with the least movement from `offset`. At the start of the
    /// game the list rests at the top and at the last move it rests at the bottom.
    func scrollOffset(from offset: CGFloat, viewport: CGFloat) -> CGFloat {
        let furthest = max(0, contentHeight - viewport)
        guard currentPly > 0 else { return 0 }
        guard let row = rowIndex(ofPly: currentPly) else { return min(max(offset, 0), furthest) }
        let top = CGFloat(row) * rowHeight
        let bottom = top + rowHeight
        var next = offset
        if top < next { next = top }
        if bottom > next + viewport { next = bottom - viewport }
        let last = lines.reversed().lazy.compactMap { line -> Int? in
            guard case .moves(let row) = line else { return nil }
            return row.blackPly ?? row.whitePly
        }.first
        if currentPly >= (last ?? 0) { next = furthest }
        return min(max(next, 0), furthest)
    }
}
