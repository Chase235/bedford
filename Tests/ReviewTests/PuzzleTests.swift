import FairPlay
import Foundation
import Rules
import Testing

@testable import Review

private let bundled = Result { try PuzzleSet.bundled() }

/// Row 00008 of the open set: Black moves first and White solves in three.
private func longPuzzle() throws -> Puzzle {
    try Puzzle(
        id: "00008", rating: 1819, deviation: 77, fen: "r6k/pp2r2p/4Rp1Q/3p4/8/1N1P2R1/PqP2bPP/7K b - - 0 24",
        moves: ["f2g3", "e6e7", "b2b1", "b3c1", "b1c1", "h6c1"])
}

/// Row 0000H of the open set: mate in one, with one stored answer.
private func mateInOne() throws -> Puzzle {
    try Puzzle(
        id: "0000H", rating: 1032, deviation: 78, fen: "r4rk1/pp3ppp/8/2bqp2b/3N4/P2Bn2P/1PPN1P2/R1BQ1RK1 w - - 1 15",
        moves: ["d1h5", "d5g2"])
}

private func move(_ uci: String) throws -> Move { try #require(Move(uci: uci)) }

private func refusalOf(_ result: Result<ViewingPermit, Refusal>) -> Refusal? {
    if case .failure(let refusal) = result { return refusal }
    return nil
}

@Suite("The puzzle bundle")
struct PuzzleBundleTests {
    @Test("The bundle holds about two thousand puzzles, each with its own id, rated from 800 to 2399")
    func size() throws {
        let set = try bundled.get()
        #expect((1800...2200).contains(set.entries.count))
        #expect(Set(set.entries.map(\.id)).count == set.entries.count)
        #expect(set.entries.allSatisfy { (800..<2400).contains($0.rating) && $0.deviation <= 110 })
        for band in stride(from: 800, to: 2400, by: 100) {
            #expect(set.entries.filter { ($0.rating - 800) / 100 == (band - 800) / 100 }.count >= 80, "band \(band)")
        }
    }

    @Test("Every bundled puzzle parses, every move of its line is legal, and it ends on a move of the solver's")
    func everyRowReplays() throws {
        let set = try bundled.get()
        var starts = Set<PositionKey>()
        for entry in set.entries {
            let puzzle = try set.puzzle(entry)
            let record = puzzle.record
            var position = record.start
            for (index, recorded) in record.moves.enumerated() {
                let next = position.applying(recorded.move)
                #expect(next != nil, "\(entry.id) ply \(index + 1) is legal")
                position = try #require(next)
            }
            #expect(record.moves.count.isMultiple(of: 2), "\(entry.id) ends on the solver's move")
            #expect(record.positions[record.moves.count - 1].sideToMove == puzzle.solver)
            if puzzle.themes.contains("mate") { #expect(position.isCheckmate, "\(entry.id) ends in mate") }
            #expect(!puzzle.themes.contains("equality"))
            starts.insert(record.start.key)
        }
        #expect(starts.count == set.entries.count)
    }

    @Test("The next puzzle is the nearest in rating among those not played, and the set starts over when all are")
    func nextNearRating() throws {
        let set = PuzzleSet(text: """
            PuzzleId,FEN,Moves,Rating,RatingDeviation,Themes
            aaaaa,8/8/8/8/8/8/8/8 w - - 0 1,a1a2 a3a4,1400,80,short
            bbbbb,8/8/8/8/8/8/8/8 w - - 0 1,a1a2 a3a4,1510,80,short
            ccccc,8/8/8/8/8/8/8/8 w - - 0 1,a1a2 a3a4,1900,80,short
            """)
        #expect(set.entries.count == 3)
        #expect(set.next(near: 1500, played: [])?.id == "bbbbb")
        #expect(set.next(near: 1500, played: ["bbbbb"])?.id == "aaaaa")
        #expect(set.next(near: 1800, played: ["bbbbb"])?.id == "ccccc")
        #expect(set.next(near: 1500, played: ["aaaaa", "bbbbb", "ccccc"])?.id == "bbbbb")
    }

    @Test("A row whose line is not legal is refused")
    func illegalRow() {
        #expect(throws: PuzzleError.illegal(id: "x", ply: 2)) {
            _ = try Puzzle(id: "x", rating: 1500, deviation: 80, fen: Position.start.fen, moves: ["e2e4", "e2e4"])
        }
        #expect(throws: PuzzleError.unreadable(id: "y")) {
            _ = try Puzzle(id: "y", rating: 1500, deviation: 80, fen: "nonsense", moves: ["e2e4", "e7e5"])
        }
    }
}

@Suite("Solving a puzzle")
struct PuzzleRunTests {
    private func run(_ puzzle: Puzzle) -> PuzzleRun { PuzzleRun(puzzle: puzzle) }

    @Test("The opponent's first move is on the board when the run opens, and the solver is to move")
    func opens() async throws {
        let puzzle = try longPuzzle()
        let run = run(puzzle)
        #expect(puzzle.solver == .white)
        #expect(run.moves.map(\.move.uci) == ["f2g3"])
        #expect(run.positions.count == 2)
        #expect(run.positions.last?.sideToMove == .white)
        #expect(run.phase == .solving && run.firstResult == nil)
    }

    @Test("Each right move brings the opponent's reply, and the last one solves the puzzle")
    func solvesTheLine() async throws {
        var run = run(try longPuzzle())
        do { let step = run.play(try move("e6e7")); #expect(step == .right(reply: run.puzzle.record.moves[2])) }
        #expect(run.moves.map(\.move.uci) == ["f2g3", "e6e7", "b2b1"])
        let second = run.play(try move("b3c1"))
        guard case .right = second else {
            Issue.record("the second move is the line's")
            return
        }
        do { let step = run.play(try move("h6c1")); #expect(step == .solved) }
        #expect(run.phase == .solved && run.firstResult == true && run.misses == 0)
        #expect(run.moves.count == 6)
        #expect(run.positions.last == run.puzzle.record.positions.last)
        do { let step = run.play(try move("c1c8")); #expect(step == .ignored) }
    }

    @Test("A wrong move is not played, counts as the result once, and the puzzle can still be finished")
    func wrongMove() async throws {
        var run = run(try longPuzzle())
        do { let step = run.play(try move("h6f6")); #expect(step == .wrong) }
        do { let step = run.play(try move("h1g1")); #expect(step == .wrong) }
        #expect(run.misses == 2 && run.firstResult == false)
        #expect(run.moves.count == 1)
        let first = run.play(try move("e6e7"))
        guard case .right = first else {
            Issue.record("the line's move is still right after a miss")
            return
        }
        _ = run.play(try move("b3c1"))
        do { let step = run.play(try move("h6c1")); #expect(step == .solved) }
        #expect(run.firstResult == false)
    }

    @Test("A move that is not legal is ignored and costs nothing")
    func illegalMove() async throws {
        var run = run(try longPuzzle())
        do { let step = run.play(try move("h1h8")); #expect(step == .ignored) }
        #expect(run.misses == 0 && run.firstResult == nil)
    }

    @Test("Any checkmate solves the puzzle, whatever the stored move is")
    func anyMateWins() async throws {
        let back = try Puzzle(
            id: "back", rating: 900, deviation: 80, fen: "6k1/2p2ppp/8/8/8/8/5PPP/RR4K1 b - - 0 1",
            moves: ["c7c6", "a1a8"])
        var run = PuzzleRun(puzzle: back)
        do { let step = run.play(try move("b1b8")); #expect(step == .solved) }
        #expect(run.firstResult == true)
        #expect(run.positions.last?.isCheckmate == true)
    }

    @Test("Castling by the king's two squares matches the stored move")
    func castles() throws {
        let puzzle = try Puzzle(
            id: "castle", rating: 1200, deviation: 80, fen: "r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1",
            moves: ["e8a8", "e1h1"])
        #expect(puzzle.record.moves.map(\.move.uci) == ["e8c8", "e1g1"])
    }

    @Test("Showing the answer puts the whole line on the board and counts as a miss")
    func showsTheAnswer() async throws {
        var run = run(try longPuzzle())
        _ = run.play(try move("e6e7"))
        run.showAnswer()
        #expect(run.phase == .shown && run.firstResult == false)
        #expect(run.moves == run.puzzle.record.moves)
        do { let step = run.play(try move("h6c1")); #expect(step == .ignored) }
    }
}

@Suite("A puzzle needs no permit")
struct PuzzlePermitTests {
    @Test("A run is built from the puzzle alone and plays on while a game starts, the lock keeping its own answer")
    func noPermit() async throws {
        let puzzle = try longPuzzle()
        let lock = await openLock(policy: .absolute)
        var run = PuzzleRun(puzzle: puzzle)
        _ = run.play(try move("e6e7"))
        try await startAnotherGame(lock)
        #expect(run.moves.count == 3 && run.positions.count == 4)
        do { let step = run.play(try move("b3c1")); #expect(step != .ignored && step != .wrong) }
        #expect(refusalOf(await lock.viewingPermit(for: puzzle.record, at: .now)) == .gameInProgress)
    }

    @Test("Under every policy, with a game in progress, a run opens, is solved, and shows its answer")
    func everyPolicy() async throws {
        for policy in [LockPolicy.absolute, .position, .lichess] {
            let lock = FairPlayLock(policy: policy)
            try await startAnotherGame(lock)
            var solved = PuzzleRun(puzzle: try longPuzzle())
            _ = solved.play(try move("e6e7"))
            _ = solved.play(try move("b3c1"))
            do { let step = solved.play(try move("h6c1")); #expect(step == .solved) }
            var shown = PuzzleRun(puzzle: try mateInOne())
            shown.showAnswer()
            #expect(shown.phase == .shown && shown.moves == shown.puzzle.record.moves)
        }
    }
}

@Suite("The puzzle rating")
struct PuzzleRatingTests {
    private func close(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

    @Test("The arithmetic matches scalachess's own test values, which skip the period step")
    func scalachessValues() {
        let a = PuzzleRating.step(
            PuzzleRating(rating: 1500, deviation: 350, volatility: 0.06), against: 1500, deviation: 350, score: 1, periods: 0)
        #expect(close(a.rating, 1662.21, 0.005) && close(a.deviation, 290.2305, 0.00005) && close(a.volatility, 0.0599993, 0.0000001))
        let b = PuzzleRating.step(
            PuzzleRating(rating: 1400, deviation: 79, volatility: 0.06), against: 1550, deviation: 110, score: 1, periods: 0)
        #expect(close(b.rating, 1422.63, 0.005) && close(b.deviation, 77.4956, 0.00005))
        let c = PuzzleRating.step(
            PuzzleRating(rating: 1200, deviation: 60, volatility: 0.053), against: 1850, deviation: 200, score: 0, periods: 0)
        #expect(close(c.rating, 1199.29, 0.005) && close(c.deviation, 59.9006, 0.00005) && close(c.volatility, 0.052999, 0.000001))
        let d = PuzzleRating.step(
            PuzzleRating(rating: 1500, deviation: 500, volatility: 0.09), against: 1500, deviation: 500, score: 1, periods: 0)
        #expect(close(d.rating, 1741, 1) && close(d.deviation, 396, 1) && close(d.volatility, 0.0899983, 0.0000001))
    }

    @Test("A new player starts at 1500 with a question mark, and a first solve of a 1500 puzzle moves it about 237")
    func firstSolve() {
        let start = PuzzleRating.start
        #expect(start.text == "1500?")
        let won = start.after(puzzleRating: 1500, puzzleDeviation: 80, won: true)
        #expect(close(won.rating - 1500, 237, 1) && close(won.deviation, 291, 1))
        let lost = start.after(puzzleRating: 1500, puzzleDeviation: 80, won: false)
        #expect(close(1500 - lost.rating, 237, 1))
    }

    @Test("The rating stays inside Lichess's limits and loses its question mark after a dozen puzzles")
    func limits() {
        var rating = PuzzleRating.start
        for index in 0..<40 {
            rating = rating.after(puzzleRating: rating.rating, puzzleDeviation: 80, won: index.isMultiple(of: 2))
            #expect((45...500).contains(rating.deviation) && rating.volatility <= 0.1 && rating.rating >= 400)
        }
        #expect(!rating.isProvisional && !rating.text.hasSuffix("?"))
        var low = PuzzleRating(rating: 420, deviation: 500, volatility: 0.09)
        low = low.after(puzzleRating: 400, puzzleDeviation: 80, won: false)
        #expect(low.rating >= 400)
    }

    @Test("Only a puzzle's first result moves the ledger, and it survives a round trip through JSON")
    func ledger() throws {
        let puzzle = try longPuzzle()
        var ledger = PuzzleLedger()
        ledger.record(puzzle, won: true)
        let once = ledger.rating
        #expect(once.rating > 1500 && ledger.played == ["00008"])
        ledger.record(puzzle, won: false)
        #expect(ledger.rating == once)
        let data = try JSONEncoder().encode(ledger)
        #expect(try JSONDecoder().decode(PuzzleLedger.self, from: data) == ledger)
    }
}
