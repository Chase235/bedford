import Review
import Rules

/// A position played out against the endgame tables until a goal is met: mate, a new queen, the pawn caught, or a
/// draw held. Each start is a position with the table's side to move; its first move plays in, as a puzzle's does.
public struct Goal: Sendable, Hashable {
    public enum Task: Sendable, Hashable {
        case mate
        case queen
        case catchThePawn
        /// Hold the draw for this many moves of the solver's.
        case hold(Int)
    }

    public let task: Task
    /// Start positions as FEN with the table's side to move, and the move it opens with in UCI.
    public let starts: [(fen: String, opening: String)]

    public init(_ task: Task, _ starts: [(fen: String, opening: String)]) {
        self.task = task
        self.starts = starts
    }

    public static func == (a: Goal, b: Goal) -> Bool { a.task == b.task && a.starts.map(\.fen) == b.starts.map(\.fen) }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(task)
        hasher.combine(starts.map(\.fen))
    }

    /// The start as a puzzle: the opening move, then the table's best answer as the stored line.
    public func puzzle(_ index: Int, id: String) -> Puzzle? {
        guard starts.indices.contains(index), let start = Position(fen: starts[index].fen),
            let opening = start.legalMoves().first(where: { $0.uci == starts[index].opening }),
            let after = start.applying(opening), let answer = GoalOracle(self).best(in: after)
        else { return nil }
        return try? Puzzle(id: id, rating: 1500, deviation: 350, fen: starts[index].fen, moves: [opening.uci, answer.uci])
    }

    /// The line above the board.
    public func mission(_ solver: Side) -> String {
        let side = solver == .white ? "White" : "Black"
        switch task {
        case .mate: return "\(side) to move. Find the checkmate."
        case .queen: return "\(side) to move. Walk the pawn all the way to queen."
        case .catchThePawn: return "\(side) to move. Catch the pawn."
        case .hold(let moves): return "\(side) to move. Hold the draw for \(Counted.cardinals[min(moves, 10)]) moves."
        }
    }
}

/// Judges goal play with the tables. A move that throws away the result is wrong; otherwise the table answers with
/// its most stubborn defence, or, when it holds the winning side, the quickest win that keeps its pieces.
public struct GoalOracle: PuzzleOracle {
    public let goal: Goal

    public init(_ goal: Goal) { self.goal = goal }

    private var needed: Outcome {
        switch goal.task {
        case .mate, .queen: .win
        case .catchThePawn, .hold: .draw
        }
    }

    public func judge(_ move: Move, in position: Position, ply: Int) -> OracleVerdict {
        guard let after = position.applying(move) else { return .wrong }
        let solver = position.sideToMove
        if after.isCheckmate { return .met }
        if goal.task == .queen, move.promotion == .queen, !attacked(move.to, by: solver.opposite, in: after) { return .met }
        if Self.result(after, by: move).flipped < needed { return .wrong }
        let pawns = after.pieces.values.contains { $0.kind == .pawn }
        switch goal.task {
        case .catchThePawn:
            if !pawns { return .met }
        case .hold(let moves):
            if (ply + 1) / 2 >= moves || !pawns { return .met }
        case .queen:
            let took = position.capturedSquare(for: move).flatMap { position.pieces[$0] }
            let theirs = after.pieces.values.contains { $0.side != solver && $0.kind != .king }
            if took.map({ $0.kind != .pawn }) == true, !theirs { return .met }
        case .mate:
            break
        }
        if after.isStalemate { return .met }
        guard let reply = answer(in: after) else { return .met }
        return .reply(reply)
    }

    public func best(in position: Position) -> Move? { answer(in: position) }

    /// The result for the side to move after `move`. Without a table, a queen that cannot be taken wins and any
    /// other promotion is scored a draw, since the bishop, knight and queen-against-rook tables are not bundled.
    static func result(_ child: Position, by move: Move) -> Outcome {
        if let known = Tablebase.outcome(child) { return known }
        guard let promotion = move.promotion else { return .draw }
        if promotion == .queen, Board.attackers(of: move.to, by: child.sideToMove, child.pieces).isEmpty { return .loss }
        return .draw
    }

    /// The move the table likes best for the side to move: the best result, then for a win the quickest one that
    /// leaves nothing to take, for a loss the longest defence, and in a draw the move that leaves the other side the
    /// fewest ways to keep it.
    func answer(in position: Position) -> Move? {
        var best: (move: Move, outcome: Outcome, score: Int)?
        for move in position.legalMoves() {
            guard let child = position.applying(move) else { continue }
            let mine = Self.result(child, by: move).flipped
            // An unknown distance ranks last, or a win that cannot be measured looks like the quickest.
            let known = Tablebase.dtz(child).map(abs)
            let distance = known ?? (mine == .win ? 999 : 0)
            let score: Int
            switch mine {
            case .win: score = (hangs(child) ? -1000 : 0) - distance - (move.promotion == .queen ? 0 : move.promotion == nil ? 0 : 500)
            // Distance to the next capture or pawn move says nothing about a rook thrown in front of the pawn.
            case .loss: score = (hangs(child) ? -1000 : 0) + distance
            case .draw: score = -keeping(child)
            }
            if best == nil || mine > best!.outcome || (mine == best!.outcome && score > best!.score) {
                best = (move, mine, score)
            }
        }
        return best?.move
    }

    /// Whether the side to move can take a piece, not a pawn, from the other side.
    private func hangs(_ position: Position) -> Bool {
        position.legalMoves().contains { move in
            guard let square = position.capturedSquare(for: move), let piece = position.pieces[square] else { return false }
            return piece.kind != .pawn
        }
    }

    /// How many replies keep the side to move from losing.
    private func keeping(_ position: Position) -> Int {
        position.legalMoves().reduce(0) { count, move in
            guard let child = position.applying(move) else { return count + 1 }
            return Self.result(child, by: move) == .win ? count : count + 1
        }
    }

    private func attacked(_ square: Square, by side: Side, in position: Position) -> Bool {
        !Board.attackers(of: square, by: side, position.pieces).isEmpty
    }
}
