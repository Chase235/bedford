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
        case .mate: return "\(side) to move. Mate the king."
        case .queen: return "\(side) to move. Walk the pawn all the way to queen."
        case .catchThePawn: return "\(side) to move. Catch the pawn."
        case .hold(let moves): return "\(side) to move. Hold the draw for \(Counted.cardinals[min(moves, 10)]) moves."
        }
    }
}

/// Judges goal play with the tables. A move that throws away the result is wrong; otherwise the table answers with
/// its most stubborn defence, or, when it holds the winning side, the quickest win.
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
        let kept = Tablebase.outcome(after)?.flipped
        if let kept, kept < needed { return .wrong }
        switch goal.task {
        case .catchThePawn:
            if !after.pieces.values.contains(where: { $0.kind == .pawn }) { return .met }
        case .hold(let moves):
            if (ply + 1) / 2 >= moves || !after.pieces.values.contains(where: { $0.kind == .pawn }) { return .met }
        case .queen:
            if !after.pieces.values.contains(where: { $0.side != solver && $0.kind != .king }) { return .met }
        case .mate:
            break
        }
        if after.isStalemate { return .met }
        guard let reply = answer(in: after) else { return .met }
        return .reply(reply)
    }

    public func best(in position: Position) -> Move? { answer(in: position) }

    /// The move the table likes best for the side to move: the best result, then the quickest win, the longest
    /// defence, or, in a draw, the move that leaves the other side the fewest ways to keep it.
    func answer(in position: Position) -> Move? {
        let moves = position.legalMoves()
        var best: (move: Move, outcome: Outcome, score: Int)?
        for move in moves {
            guard let child = position.applying(move) else { continue }
            let theirs = Tablebase.outcome(child) ?? (move.promotion != nil ? .loss : .draw)
            let mine = theirs.flipped
            let distance = abs(Tablebase.dtz(child) ?? 0)
            let score: Int
            switch mine {
            case .win: score = -distance
            case .loss: score = distance
            case .draw: score = -keeping(child)
            }
            if best == nil || mine > best!.outcome || (mine == best!.outcome && score > best!.score) {
                best = (move, mine, score)
            }
        }
        return best?.move
    }

    /// How many replies keep the side to move from losing.
    private func keeping(_ position: Position) -> Int {
        position.legalMoves().reduce(0) { count, move in
            guard let child = position.applying(move), let theirs = Tablebase.outcome(child) else { return count + 1 }
            return theirs == .win ? count : count + 1
        }
    }

    private func attacked(_ square: Square, by side: Side, in position: Position) -> Bool {
        !Board.attackers(of: square, by: side, position.pieces).isEmpty
    }
}
