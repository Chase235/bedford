import Board
import FairPlay
import Foundation
import Observation
import Review
import Rules
import Telemetry

/// A word button the status line offers while a puzzle is open.
public struct PuzzleAction: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String

    static let next = PuzzleAction(id: "puzzle.next", title: CommandID.nextPuzzle.title)
    static let answer = PuzzleAction(id: "puzzle.answer", title: CommandID.puzzleAnswer.title)
    static let takeBack = PuzzleAction(id: "puzzle.takeback", title: "Take back")
}

/// A puzzle on the board, as a value the views draw.
public struct PuzzleState: Sendable, Hashable {
    /// A move the board plays in: the opponent's first move, or its reply to a right move.
    public struct Arrival: Sendable, Hashable {
        public var before: BoardModel
        public var move: Move
    }

    public var id: String
    public var board: BoardModel
    public var arrival: Arrival?
    public var top: StripState
    public var bottom: StripState
    public var statusLine: String
    public var actions: [PuzzleAction]
    public var moves: [MoveRow]
    public var ply: Int
    public var plyCount: Int
    public var isOver: Bool
    /// One more for every answer the board has to show, so two wrong moves in a row are two changes.
    public var beat: Int
}

enum PuzzleWords {
    static func find(_ side: Side) -> String { "Your move. Find the best move for \(side == .white ? "White" : "Black")." }
    static let right = "Right move. Find the next one."
    static let wrong = "Wrong move. The miss is already counted."
    static let firstWrong = "Wrong move. This puzzle now counts as missed."
    static let skipped = "Skipped."
    static let solved = "Solved."
    static let wrongPlain = "Wrong move."
    static let shown = "The answer."
    static let steps = "The arrows step through it."
    static let countsAsMissed = "It counts as missed."

    /// "Rating 1512, up 12." after a puzzle's first result moves the rating.
    static func change(_ rating: PuzzleRating, _ change: Int?) -> String? {
        guard let change else { return nil }
        let figure = "Rating \(Int(rating.rating))"
        if change == 0 { return figure + "." }
        return figure + (change > 0 ? ", up \(change)." : ", down \(-change).")
    }
    static let unreadable = "The puzzles could not be read, so none was opened. Update Bedford and try again."

    /// A rating still settling is said as about, where Lichess writes a question mark.
    static func rating(_ rating: PuzzleRating) -> String {
        (rating.isProvisional ? "Rating about " : "Rating ") + String(Int(rating.rating))
    }
}

/// What the model holds for puzzles. The views read `state` and `rating`, and the rest is not drawn.
@MainActor @Observable
public final class PuzzleDesk {
    public internal(set) var state: PuzzleState?
    public internal(set) var rating = PuzzleRating.start

    @ObservationIgnored var run: PuzzleRun?
    @ObservationIgnored var viewPly: Int?
    @ObservationIgnored var note: String?
    @ObservationIgnored var arrival: PuzzleState.Arrival?
    @ObservationIgnored var beat = 0
    /// The wrong move, held on the board until the solver takes it back.
    @ObservationIgnored var wrongMove: Move?
    /// What the puzzle's first result did to the rating, for the solved and answer lines.
    @ObservationIgnored var change: Int?
    @ObservationIgnored var ledger = PuzzleLedger()
    /// A Journeys step or review on the board. Its results go to the journal and leave the rating alone.
    @ObservationIgnored var lesson: Lesson?
    /// Puzzles passed over since launch, so Next puzzle does not hand the same one back.
    @ObservationIgnored var skipped: Set<String> = []
    @ObservationIgnored var defaults: UserDefaults?
    @ObservationIgnored var set: PuzzleSet?
    /// A test puts its own set here. Otherwise the bundled one is read the first time a puzzle is asked for.
    @ObservationIgnored var source: @Sendable () throws -> PuzzleSet = { try PuzzleSet.bundled() }

    static let ledgerKey = "bedford.puzzles"

    public init() {}

    func load(_ defaults: UserDefaults?) {
        self.defaults = defaults
        guard let data = defaults?.data(forKey: Self.ledgerKey),
            let stored = try? JSONDecoder().decode(PuzzleLedger.self, from: data)
        else { return }
        ledger = stored
        rating = stored.rating
    }

    func puzzleSet() -> PuzzleSet? {
        if set == nil { set = try? source() }
        return set
    }

    /// Takes the run's first result into the ledger, once, and keeps it on this Mac.
    func settle(_ run: PuzzleRun) {
        guard lesson == nil, let won = run.firstResult, !ledger.played.contains(run.puzzle.id) else { return }
        let before = Int(ledger.rating.rating)
        ledger.record(run.puzzle, won: won)
        rating = ledger.rating
        let change = Int(ledger.rating.rating) - before
        self.change = change
        Telemetry.capture(won ? .puzzleSolved(rating: run.puzzle.rating, change: change) : .puzzleMissed(rating: run.puzzle.rating, change: change))
        if let data = try? JSONEncoder().encode(ledger) { defaults?.set(data, forKey: Self.ledgerKey) }
    }

    func clear() {
        lesson = nil
        wrongMove = nil
        change = nil
        run = nil
        state = nil
        viewPly = nil
        note = nil
        arrival = nil
    }
}
