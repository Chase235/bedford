import Foundation
import Review
import Rules
import Testing

@testable import Journeys

@Suite(.enabled(if: ProcessInfo.processInfo.environment["FORK_SCOUT"] != nil)) struct ZZForkScout {
    @Test func rates() throws {
        let set = try JourneyPuzzles.bundled()
        let step = Catalog.forks.steps[0]
        let forks = Array(step.entries(in: set).prefix(60))
        var hits = 0, sameMove = 0
        let clock = ContinuousClock.now
        for entry in forks {
            let puzzle = try set.puzzle(entry)
            let facing = puzzle.record.positions[1]
            let answer = puzzle.record.moves[1].move
            let other = facing.legalMoves().first { $0 != answer && facing.applying($0).map { FactSheet.find(before: facing, after: $0, move: $0 == $0 ? answer : answer, mover: facing.sideToMove).isEmpty } ?? false } ?? facing.legalMoves().first { $0 != answer }!
            if let found = ForkFinder.best(in: facing, besides: other) {
                hits += 1
                if found.move == answer { sameMove += 1 }
            }
        }
        print("knight forks: \(hits)/\(forks.count) found, \(sameMove) same move, \(ContinuousClock.now - clock)")
        let calm = set.entries.filter { $0.themeList.contains("rookEndgame") || $0.themeList.contains("mateIn1") }.prefix(60)
        var false_ = 0
        for entry in calm {
            let puzzle = try set.puzzle(entry)
            let facing = puzzle.record.positions[1]
            if ForkFinder.best(in: facing, besides: puzzle.record.moves[1].move) != nil { false_ += 1 }
        }
        print("other themes, played the answer: \(false_)/\(calm.count) flagged")
    }
}
