import Review
import Rules
import Testing

@testable import Journeys

struct SentenceTests {
    func sheet(_ id: String, at ply: Int) throws -> FactSheet {
        let set = try JourneyPuzzles.bundled()
        let puzzle = try set.puzzle(try #require(set.entries.first { $0.id == id }))
        let moves = puzzle.record.moves.map(\.move)
        var p = puzzle.record.start
        for m in moves[..<ply] { p = p.applying(m)! }
        return try #require(FactSheet(before: p, line: Array(moves[ply...])))
    }

    func fork(_ s: FactSheet) -> Claim? { s.claims.first { if case .fork = $0 { true } else { false } } }

    @Test func kingComesFirstInAFork() throws {
        let s = try sheet("PpKgk", at: 1)
        #expect(s.sentence(try #require(fork(s))) == "The knight on d5 hits the king and the queen.")
        #expect(s.sentence(.check) == "Nd5+ is check.")
    }

    @Test func twoOfAKindReadAsBoth() throws {
        let s = try sheet("DG9DE", at: 1)
        #expect(s.sentence(try #require(fork(s))) == "The knight on b5 hits both rooks.")
    }

    @Test func articles() {
        #expect(FactSheet.article("fork") == "a ")
        #expect(FactSheet.article("x-ray attack") == "an ")
        #expect(FactSheet.article("Anastasia's mate") == "")
    }
}

@Suite struct HintWordsTests {
    @Test func climbsFromAQuestionToTheLine() throws {
        let set = try JourneyPuzzles.bundled()
        let puzzle = try set.puzzle(id: "PpKgk")
        let lines = Rung.allCases.compactMap { HintWords.line($0, puzzle: puzzle, ply: 1, theme: "fork") }
        #expect(lines.count == 5)
        #expect(lines[0] == "What checks do you have?")
        #expect(lines[1] == "There's a fork in here somewhere.")
        #expect(lines[2].hasPrefix("Pick up the knight on "))
        #expect(lines[3] == "Play Nd5+.")
        #expect(lines[4].contains("The knight on d5 hits the king and the queen."))
    }
}

@Suite struct MissionTests {
    @Test func namesTheStepsIdeaAndNothingElseWithout() throws {
        let set = try JourneyPuzzles.bundled()
        let fork = try set.puzzle(id: "PpKgk")
        #expect(HintWords.mission(fork, theme: "fork") == "Black to move. Find the fork.")
        #expect(HintWords.mission(fork, theme: nil) == "Black to move. Take what the position gives.")
        #expect(HintWords.reason(puzzle: fork, ply: 1) == "The knight on d5 hits the king and the queen.")
    }
}
