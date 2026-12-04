import AppKit
import Design
import Rules

extension BoardView {
    func markSpec() -> MarkSpec {
        var spec = MarkSpec()
        if let air = model.placedMove ?? model.premove ?? stashedPlaced ?? model.triedMove {
            spec.tints = boardPalette.tints(for: air, kind: .placed)
        } else {
            spec.tints = boardPalette.tints(for: shown.lastMove, kind: .sent)
        }
        if legalMarksShown, let sel = selection, promotion == nil {
            for square in sel.legal.sorted(by: { $0.name < $1.name }) {
                if model.position.capturedSquare(for: Move(from: sel.square, to: square)) != nil {
                    spec.legalCapture.append(square)
                } else {
                    spec.legalEmpty.append(square)
                }
            }
        }
        spec.check = shown.check
        if let l = landing { spec.frames.append(l) }
        if steering, let c = cursor, c != landing { spec.frames.append(c) }
        spec.arrows = arrows
        spec.marks = markedSquares.sorted { $0.name < $1.name }
        return spec
    }

    func refreshMarks() {
        stage.draw(markSpec())
        refreshAccessibility()
    }
}

enum Announcement {
    static func text(
        _ move: Move, before: Position, resulting: BoardModel?, check: Bool, yourMove: Bool
    ) -> String {
        let piece = before.piece(at: move.from)
        var words: String
        if let rook = before.castlingRookMove(for: move) {
            words = rook.to.file == 5 ? "Castles kingside." : "Castles queenside."
        } else {
            let name = (piece?.kind.rawValue ?? "piece").capitalized
            let takes = before.capturedSquare(for: move) != nil
            words = takes ? "\(name) takes \(move.to.name)" : "\(name) to \(move.to.name)"
            if let promotion = move.promotion { words += ", promotes to \(promotion.rawValue)" }
            words += "."
        }
        if check || resulting?.checkSquare != nil { words += " Check." }
        if yourMove { words += " Your move." }
        return words
    }
}

extension BoardView {
    func announce(
        _ move: Move, before: Position, resulting: BoardModel?, mine: Bool, yourMove: Bool, check: Bool = false
    ) {
        say(Announcement.text(move, before: before, resulting: resulting, check: check, yourMove: yourMove))
    }

    func say(_ words: String) {
        lastAnnouncement = words
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    public override func isAccessibilityElement() -> Bool { true }

    public override func accessibilityRole() -> NSAccessibility.Role? { .grid }

    public override func accessibilityLabel() -> String? { "Board" }

    /// The 64 squares in reading order. An element lives as long as the board does, so VoiceOver keeps its place.
    public override func accessibilityChildren() -> [Any]? {
        if elements.isEmpty {
            for square in Square.all { elements[square] = BoardSquareElement(parent: self, square: square) }
            refreshAccessibility()
        }
        var ordered: [BoardSquareElement] = []
        for row in 0..<8 {
            for column in 0..<8 {
                if let square = geometry.square(column: column, row: row), let element = elements[square] {
                    ordered.append(element)
                }
            }
        }
        return ordered
    }

    public func accessibilityFocusedUIElement() -> Any? {
        guard let cursor else { return nil }
        _ = accessibilityChildren()
        return elements[cursor]
    }

    /// Exactly the squares that carry a legal mark now, so VoiceOver hears what a sighted player sees.
    var legalSquaresDrawn: Set<Square> {
        guard legalMarksShown, let sel = selection, promotion == nil else { return [] }
        return sel.legal
    }

    func squareDescription(_ square: Square) -> String {
        guard let node = nodes[square] else { return "\(square.name), empty" }
        return "\(square.name), \(node.side.rawValue) \(node.kind.rawValue)"
    }
}

extension BoardView {
    func refreshAccessibility() {
        guard !elements.isEmpty else { return }
        let legal = legalSquaresDrawn
        for (square, element) in elements {
            let words = squareDescription(square)
            element.setAccessibilityLabel(legal.contains(square) ? words + ", legal" : words)
            element.setAccessibilityFrameInParentSpace(squareFrame(square))
        }
        if legal != legalLabelled {
            legalLabelled = legal
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
    }
}

final class BoardSquareElement: NSAccessibilityElement {
    let square: Square
    private weak var board: BoardView?

    @MainActor
    init(parent: BoardView, square: Square) {
        self.square = square
        board = parent
        super.init()
        setAccessibilityParent(parent)
        setAccessibilityRole(.cell)
    }

    /// Picks up the piece on this square, or puts the held piece down here.
    override func accessibilityPerformPress() -> Bool {
        let board = board, square = square
        return MainActor.assumeIsolated { board?.activate(square) ?? false }
    }
}
