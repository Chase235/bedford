import Foundation
import Review
import Rules
import Testing

@testable import Journeys

@Suite struct OwnGamesTests {
    static let immortal = """
        e4 e5 f4 exf4 Bc4 Qh4+ Kf1 b5 Bxb5 Nf6 Nf3 Qh6 d3 Nh5 Nh4 Qg5 Nf5 c6 g4 Nf6 Rg1 cxb5 h4 Qg6 h5 Qg5 Qf3 Ng8 \
        Bxf4 Qf6 Nc3 Bc5 Nd5 Qxb2 Bd6 Bxg1 e5 Qxa1+ Ke2 Na6 Nxg7+ Kd8 Qf6+ Nxf6 Be7#
        """.split(separator: " ").map(String.init)

    /// A knight fork from the bundle, replayed as a game where the player made some other move.
    static func walkedPast() throws -> (Puzzle, [MissedFork])? {
        let set = try JourneyPuzzles.bundled()
        for id in Catalog.forks.steps[0].concept {
            let puzzle = try set.puzzle(id: id)
            let facing = puzzle.record.positions[1]
            guard let other = facing.legalMoves().first(where: { $0 != puzzle.record.moves[1].move && facing.capturedSquare(for: $0) == nil })
            else { continue }
            let sans = [puzzle.record.moves[0].san, facing.san(for: other)]
            let found = ForkFinder.missed(game: "g", sans: sans, player: puzzle.solver, from: puzzle.record.start)
            if !found.isEmpty { return (puzzle, found) }
        }
        return nil
    }

    @Test func aForkWalkedPastBecomesAPuzzle() throws {
        let (puzzle, found) = try #require(try Self.walkedPast())
        #expect(found.count == 1)
        let fork = try #require(found.first)
        #expect(fork.moves.count == 4)
        #expect(fork.moves[1] == puzzle.record.moves[1].move.uci)
        let served = try #require(fork.puzzle())
        #expect(served.solver == puzzle.solver)
    }

    @Test func playingTheForkIsNotAMiss() throws {
        let (puzzle, _) = try #require(try Self.walkedPast())
        let sans = [puzzle.record.moves[0].san, puzzle.record.moves[1].san]
        #expect(ForkFinder.missed(game: "g", sans: sans, player: puzzle.solver, from: puzzle.record.start).isEmpty)
    }

    @Test func aWholeGameReadsQuickly() {
        let clock = ContinuousClock.now
        _ = ForkFinder.scan([.init(id: "a", sans: Self.immortal, player: .black), .init(id: "b", sans: Self.immortal, player: .white)])
        #expect(ContinuousClock.now - clock < .seconds(10))
    }

    @Test func aForkNearAGameInProgressIsHeldBack() throws {
        let (_, found) = try #require(try Self.walkedPast())
        let fork = try #require(found.first)
        let facing = try #require(fork.facing)
        let placement = String(facing.fen.split(separator: " ")[0])
        #expect(ForkFinder.held(found, near: [placement]) == [fork.id])
        let move = try #require(facing.legalMoves().first)
        let next = try #require(facing.applying(move))
        #expect(ForkFinder.held(found, near: [String(next.fen.split(separator: " ")[0])]) == [fork.id])
        let far = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
        #expect(ForkFinder.held(found, near: [far]).isEmpty)
    }

    @Test func theJournalServesOwnForksAndPassesOverTheStepWithoutThem() throws {
        let (_, found) = try #require(try Self.walkedPast())
        let journey = Catalog.forks
        let own = try #require(journey.steps.firstIndex { $0.ownGames })
        var journal = Journal()
        for step in journey.steps[..<own] {
            for _ in 0..<5 { journal.recordOwn(step.id + "x", step: step, in: journey, firstTry: true, now: .distantPast) }
            journal.recordOwn(step.id + "y", step: step, in: journey, firstTry: true, now: .now)
        }
        #expect(journal.current(journey) == own + 1)
        journal.addScanned(games: ["g"], found: found)
        #expect(journal.current(journey) == own)
        #expect(journal.nextOwnFork()?.id == found[0].id)
        #expect(journal.nextOwnFork(holding: [found[0].id]) == nil)
    }

    @Test func aJournalFromAnEarlierBuildStillReads() throws {
        var journal = Journal()
        journal.start(Catalog.forks)
        var saved = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(journal)) as? [String: Any])
        for key in ["level", "placed", "ownForks", "scannedGames"] { saved[key] = nil }
        let old = try JSONSerialization.data(withJSONObject: saved)
        let read = try JSONDecoder().decode(Journal.self, from: old)
        #expect(read.active == ["forks"])
        #expect(read.ownForks.isEmpty)
    }
}
