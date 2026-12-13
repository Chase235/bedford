import Foundation
import Testing

@testable import Journeys

struct HintLadderTests {
    let facts = HintFacts(focus: "undefended", theme: "fork", square: "e5", line: ["e5f7", "e8f7", "d1h5"])
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func climbsFiveRungsThenStops() {
        var h = HintLadder(facts: facts)
        let rungs = (0..<6).map { h.climb(now: t0 + Double($0) * 10) }
        #expect(rungs == [.look, .idea, .piece, .move, .line, nil])
    }

    @Test func fastSkippingWaits() {
        var h = HintLadder(facts: facts)
        #expect(h.nextReady(now: t0) == t0)
        _ = h.climb(now: t0)
        #expect(h.nextReady(now: t0 + 1) == t0 + 5)
        #expect(h.nextReady(now: t0 + 9) == t0 + 9)
    }

    @Test func gradesFollowTheHelpGiven() {
        var h = HintLadder(facts: facts)
        #expect(h.firstTry && h.grade(solved: true) == .good)
        h.recordWrongMove()
        #expect(!h.firstTry && h.grade(solved: true) == .hard)

        var hinted = HintLadder(facts: facts)
        for i in 0..<3 { _ = hinted.climb(now: t0 + Double(i) * 10) }
        #expect(hinted.grade(solved: true) == .hard)
        _ = hinted.climb(now: t0 + 40)
        #expect(hinted.grade(solved: true) == .again)
        #expect(HintLadder(facts: facts).grade(solved: false) == .again)
    }

    @Test func explanationChoicesCheckAgainstTags() throws {
        let q = try #require(SelfExplanation(
            theme: "pin", puzzleThemes: ["pin", "middlegame"], journeyThemes: ["fork", "pin", "hangingPiece"]))
        #expect(q.choices == ["fork", "pin", "skewer"])
        #expect(q.check("pin") && !q.check("skewer"))
        #expect(SelfExplanation(theme: "fork", puzzleThemes: ["pin"], journeyThemes: []) == nil)
    }

    @Test func explanationNeverOffersACarriedTheme() throws {
        let q = try #require(SelfExplanation(
            theme: "pin", puzzleThemes: ["pin", "skewer"], journeyThemes: ["fork", "hangingPiece"]))
        #expect(!q.choices.contains("skewer"))
    }
}
