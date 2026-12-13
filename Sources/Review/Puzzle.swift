import FairPlay
import Foundation
import Rules

/// One puzzle from the open Lichess set. The first move of its line is the opponent's, and the solver answers it.
public struct Puzzle: Sendable, Hashable, Identifiable {
    public let id: String
    public let rating: Int
    public let deviation: Int
    public let themes: [String]
    /// The position before the opponent's move and the whole line.
    public let record: GameRecord

    public var solver: Side { record.start.sideToMove.opposite }

    public init(id: String, rating: Int, deviation: Int, themes: [String] = [], fen: String, moves: [String]) throws {
        guard let start = Position(fen: fen) else { throw PuzzleError.unreadable(id: id) }
        guard moves.count >= 2, moves.count.isMultiple(of: 2) else { throw PuzzleError.unreadable(id: id) }
        var position = start
        var line: [RecordedMove] = []
        for text in moves {
            guard let move = UCI.normalize(text, in: position), let next = position.applying(move) else {
                throw PuzzleError.illegal(id: id, ply: line.count + 1)
            }
            line.append(RecordedMove(move: move, san: position.san(for: move)))
            position = next
        }
        self.id = id
        self.rating = rating
        self.deviation = deviation
        self.themes = themes
        record = try GameRecord(tags: ["Event": "Puzzle " + id], start: start, moves: line)
    }
}

public enum PuzzleError: Error, Sendable, Hashable {
    case missing
    case unreadable(id: String)
    case illegal(id: String, ply: Int)
}

/// The bundled puzzles. A row is read into a puzzle only when it is asked for, so loading the set replays nothing.
public struct PuzzleSet: Sendable {
    public struct Entry: Sendable, Hashable, Identifiable {
        public let id: String
        public let rating: Int
        public let deviation: Int
        let fen: String
        let moves: String
        let themes: String

        /// The Lichess theme names this puzzle carries.
        public var themeList: [String] { themes.split(separator: " ").map(String.init) }
    }

    public let entries: [Entry]

    public init(text: String) {
        entries = text.split(separator: "\n").dropFirst().compactMap { line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == 6, let rating = Int(fields[3]), let deviation = Int(fields[4]) else { return nil }
            return Entry(
                id: String(fields[0]), rating: rating, deviation: deviation, fen: String(fields[1]),
                moves: String(fields[2]), themes: String(fields[5]))
        }
    }

    public static func bundled() throws -> PuzzleSet {
        guard let folder = Bundle.module.url(forResource: "Puzzles", withExtension: nil),
            let text = try? String(contentsOf: folder.appendingPathComponent("puzzles.csv"), encoding: .utf8)
        else { throw PuzzleError.missing }
        return PuzzleSet(text: text)
    }

    public func puzzle(_ entry: Entry) throws -> Puzzle {
        try Puzzle(
            id: entry.id, rating: entry.rating, deviation: entry.deviation,
            themes: entry.themes.split(separator: " ").map(String.init), fen: entry.fen,
            moves: entry.moves.split(separator: " ").map(String.init))
    }

    public func puzzle(id: String) throws -> Puzzle {
        guard let entry = entries.first(where: { $0.id == id }) else { throw PuzzleError.missing }
        return try puzzle(entry)
    }

    /// The puzzle nearest `rating` among those not in `played`. With every puzzle played it starts over.
    public func next(near rating: Double, played: Set<String>) -> Entry? {
        let fresh = entries.filter { !played.contains($0.id) }
        return (fresh.isEmpty ? entries : fresh).min { a, b in
            let da = abs(Double(a.rating) - rating), db = abs(Double(b.rating) - rating)
            return da == db ? a.id < b.id : da < db
        }
    }
}

/// What the solver's move did.
public enum PuzzleStep: Sendable, Hashable {
    /// The move was the line's. `reply` is the opponent's answer, already played.
    case right(reply: RecordedMove)
    case solved
    case wrong
    /// Not the solver's turn, not a legal move, or the puzzle is over.
    case ignored
}

/// Judges a puzzle with no fixed line, such as an endgame played out against a table: any move that keeps the
/// result is right, and the judge picks the reply.
public protocol PuzzleOracle: Sendable {
    /// What the solver's move does. `ply` is how many moves are on the board before it.
    func judge(_ move: Move, in position: Position, ply: Int) -> OracleVerdict
    /// The best move for the side to move, for showing the answer.
    func best(in position: Position) -> Move?
}

public enum OracleVerdict: Sendable, Hashable {
    case wrong
    /// The move meets the goal.
    case met
    /// The move keeps the result, and this is the answer to it.
    case reply(Move)
}

/// One puzzle being solved. It needs no permit: it holds only what the bundled puzzle holds.
public struct PuzzleRun: Sendable {
    public enum Phase: Sendable, Hashable {
        case solving, solved, shown
    }

    public let puzzle: Puzzle
    public private(set) var phase = Phase.solving
    /// How many wrong moves were tried.
    public private(set) var misses = 0
    /// The first result, which is the only one the rating takes. Nil until a miss, the answer or the solution.
    public private(set) var firstResult: Bool?
    private var line: [RecordedMove]
    private var reached: [Position]
    /// Set for a puzzle with no fixed line. The stored line then only supplies the opening move.
    public let oracle: (any PuzzleOracle)?

    public init(puzzle: Puzzle, oracle: (any PuzzleOracle)? = nil) {
        self.puzzle = puzzle
        self.oracle = oracle
        line = [puzzle.record.moves[0]]
        reached = Array(puzzle.record.positions.prefix(2))
    }

    /// The moves on the board, the opponent's first move included.
    public var moves: [RecordedMove] { line }

    /// `positions[0]` is the puzzle's start and `positions[n]` follows move n.
    public var positions: [Position] { reached }

    public var isSolversTurn: Bool { phase == .solving }

    /// The solver's move. The line's own move is right, and so is any checkmate.
    public mutating func play(_ move: Move) -> PuzzleStep {
        guard phase == .solving, let position = reached.last, let after = position.applying(move) else { return .ignored }
        if let oracle { return play(move, position: position, after: after, oracle: oracle) }
        let stored = puzzle.record.moves
        let mates = after.isCheckmate
        guard mates || stored[line.count].move == move else {
            misses += 1
            if firstResult == nil { firstResult = false }
            return .wrong
        }
        line.append(RecordedMove(move: move, san: position.san(for: move)))
        reached.append(after)
        if mates || line.count == stored.count {
            phase = .solved
            if firstResult == nil { firstResult = true }
            return .solved
        }
        let reply = stored[line.count]
        line.append(reply)
        reached.append(puzzle.record.positions[line.count])
        return .right(reply: reply)
    }

    private mutating func play(_ move: Move, position: Position, after: Position, oracle: any PuzzleOracle) -> PuzzleStep {
        let verdict = oracle.judge(move, in: position, ply: line.count)
        if verdict == .wrong {
            misses += 1
            if firstResult == nil { firstResult = false }
            return .wrong
        }
        line.append(RecordedMove(move: move, san: position.san(for: move)))
        reached.append(after)
        guard case .reply(let answer) = verdict, let next = after.applying(answer) else {
            phase = .solved
            if firstResult == nil { firstResult = true }
            return .solved
        }
        let reply = RecordedMove(move: answer, san: after.san(for: answer))
        line.append(reply)
        reached.append(next)
        return .right(reply: reply)
    }

    /// Puts the whole line on the board and counts the puzzle as failed.
    public mutating func showAnswer() {
        guard phase == .solving else { return }
        if firstResult == nil { firstResult = false }
        if let oracle {
            while line.count < 120, let position = reached.last, let move = oracle.best(in: position), let after = position.applying(move) {
                let verdict = oracle.judge(move, in: position, ply: line.count)
                line.append(RecordedMove(move: move, san: position.san(for: move)))
                reached.append(after)
                guard case .reply(let answer) = verdict, let next = after.applying(answer) else { break }
                line.append(RecordedMove(move: answer, san: after.san(for: answer)))
                reached.append(next)
            }
            phase = .shown
            return
        }
        line = puzzle.record.moves
        reached = puzzle.record.positions
        phase = .shown
    }
}
