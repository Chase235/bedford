import Rules

/// Moves the player has set down past the real game to look at. They stay on this Mac.
struct TryLine: Sendable, Hashable {
    /// The real position the line starts from, and how many real moves came before it.
    private(set) var base: Position
    private(set) var basePly: Int
    private(set) var moves: [Move] = []
    /// `positions[n]` follows `moves[n]`.
    private(set) var positions: [Position] = []
    /// How many of the line's moves the board shows. Zero is the real position.
    private(set) var cursor = 0
    /// The last change was a step, so the board cuts to it.
    private(set) var stepped = false

    init(base: Position, basePly: Int) {
        self.base = base
        self.basePly = basePly
    }

    var count: Int { moves.count }
    var shown: Position { cursor == 0 ? base : positions[cursor - 1] }
    var shownMove: Move? { cursor == 0 ? nil : moves[cursor - 1] }

    /// Sets a move down after the shown one, dropping any tried moves past it. False when it is not legal there.
    mutating func play(_ move: Move) -> Bool {
        let from = shown
        guard let legal = UCI.normalize(move.uci, in: from), let next = from.applying(legal) else { return false }
        moves.removeSubrange(cursor...)
        positions.removeSubrange(cursor...)
        moves.append(legal)
        positions.append(next)
        cursor = moves.count
        stepped = false
        return true
    }

    /// False when the cursor is already at that end.
    mutating func step(to target: Int) -> Bool {
        let clamped = min(max(target, 0), moves.count)
        guard clamped != cursor else { return false }
        cursor = clamped
        stepped = true
        return true
    }

    /// The real game played the line's first `played` moves, so the line starts after them. The board keeps the
    /// position it showed, and never falls back before the line's next move.
    mutating func advance(by played: Int) {
        guard played > 0, played <= moves.count else { return }
        base = positions[played - 1]
        basePly += played
        moves.removeFirst(played)
        positions.removeFirst(played)
        cursor = min(moves.count, max(cursor - played, 1))
        stepped = false
    }
}

/// The tried line as Moves and the status line read it.
public struct TriedLineState: Sendable, Hashable {
    public var count: Int
    public var cursor: Int
    /// The first ply in Moves that is tried and was never played.
    public var firstPly: Int
    /// The one move Return would send, numbered, or nil when nothing can be sent.
    public var sends: String?
    /// The board cuts to a step and does not slide.
    public var stepped: Bool

    public var canStepForward: Bool { cursor < count }
}

enum TryLineWords {
    static let cleared = "The game went another way, so the beta moves were cleared."
    static let how = "Move any piece to make a beta move. Only Return sends a move."

    static func numbered(_ move: Move, in position: Position) -> String {
        let dots = position.sideToMove == .white ? "." : "..."
        return "\(position.fullMoveNumber)\(dots) \(position.san(for: move))"
    }

    /// With the game's own placed move under the line, Escape takes that move back too, and the words say so.
    static func status(count: Int, sends: String?, placedBelow: Bool) -> String {
        guard placedBelow, let sends else { return status(count: count, sends: sends) }
        let after = count - 1
        guard after > 0 else { return "\(sends) is placed. Return sends it. Escape takes it back." }
        let beta = after == 1 ? "1 beta move" : "\(after) beta moves"
        return "\(sends) is placed, with \(beta) after it. Return sends it. Escape takes back \(sends) and clears the beta moves."
    }

    static func status(count: Int, sends: String?) -> String {
        guard count > 0 else { return "Beta moves are not played. Escape clears them." }
        let beta = count == 1 ? "1 beta move." : "\(count) beta moves."
        let clears = count == 1 ? "Escape clears it." : "Escape clears them."
        guard let sends else { return beta + " " + clears }
        return beta + " Return sends \(sends). " + clears
    }
}
