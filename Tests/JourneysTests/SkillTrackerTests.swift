import Foundation
import Review
import Testing

@testable import Journeys

struct SkillTrackerTests {
    let global = PuzzleRating(rating: 1600, deviation: 80, volatility: 0.06)

    @Test func weightsFollowLichess() {
        #expect(StepWeight.of(servedAs: "mix", won: true, puzzleDeviation: 80) == 1)
        #expect(StepWeight.of(servedAs: "mateIn1", won: true, puzzleDeviation: 80) == 0.1)
        #expect(StepWeight.of(servedAs: "backRankMate", won: false, puzzleDeviation: 80) == 0.4)
        #expect(StepWeight.of(servedAs: "fork", won: true, puzzleDeviation: 80) == 0.2)
        #expect(StepWeight.of(servedAs: "fork", won: false, puzzleDeviation: 80) == 0.7)
        #expect(StepWeight.of(servedAs: "rookEndgame", won: true, puzzleDeviation: 80) == 0.7)
        #expect(StepWeight.of(servedAs: "rookEndgame", won: false, puzzleDeviation: 80) == 0.8)
        #expect(StepWeight.of(servedAs: "fork", won: true, puzzleDeviation: 200) == 0.1)
    }

    @Test func newThemeStartsAtGlobal() {
        var t = SkillTracker()
        #expect(t.strength(of: "fork", global: global) == 1600)
        t.record(puzzleThemes: ["fork"], servedAs: "mix", puzzleRating: 1600, puzzleDeviation: 80, won: true, global: global)
        #expect(t.themes["fork"]!.rating.rating > 1600)
    }

    @Test func labeledWinMovesLessThanMixWin() {
        var labeled = SkillTracker(), mixed = SkillTracker()
        labeled.record(puzzleThemes: ["fork"], servedAs: "fork", puzzleRating: 1600, puzzleDeviation: 80, won: true, global: global)
        mixed.record(puzzleThemes: ["fork"], servedAs: "mix", puzzleRating: 1600, puzzleDeviation: 80, won: true, global: global)
        let gainLabeled = labeled.themes["fork"]!.rating.rating - 1600
        let gainMixed = mixed.themes["fork"]!.rating.rating - 1600
        #expect(gainLabeled > 0 && gainLabeled < gainMixed * 0.25)
    }

    @Test func strengthIsPulledTowardGlobalUntilEvidenceBuilds() {
        var t = SkillTracker()
        for _ in 0..<8 {
            t.record(puzzleThemes: ["pin"], servedAs: "mix", puzzleRating: 1300, puzzleDeviation: 80, won: false, global: global)
        }
        let own8 = t.themes["pin"]!.rating.rating, shown8 = t.strength(of: "pin", global: global)
        #expect(own8 < shown8 && shown8 < 1600)
        #expect((shown8 - own8) > (1600 - shown8))
        for _ in 0..<72 {
            t.record(puzzleThemes: ["pin"], servedAs: "mix", puzzleRating: 1300, puzzleDeviation: 80, won: false, global: global)
        }
        let own80 = t.themes["pin"]!.rating.rating, shown80 = t.strength(of: "pin", global: global)
        #expect((shown80 - own80) < (1600 - shown80))
    }

    @Test func everyThemeOnThePuzzleMoves() {
        var t = SkillTracker()
        t.record(puzzleThemes: ["fork", "middlegame", "fork"], servedAs: "mix", puzzleRating: 1500, puzzleDeviation: 80, won: true, global: global)
        #expect(t.themes["fork"]!.attempts == 1)
        #expect(t.themes["middlegame"]!.attempts == 1)
    }

    @Test func weakListNeedsEvidence() {
        var t = SkillTracker()
        for won in [false, false, true, true, true] {
            t.record(puzzleThemes: ["skewer"], servedAs: "mix", puzzleRating: 1400, puzzleDeviation: 80, won: won, global: global)
        }
        #expect(t.weakThemes(global: global).isEmpty)
        t.record(puzzleThemes: ["skewer"], servedAs: "mix", puzzleRating: 1400, puzzleDeviation: 80, won: false, global: global)
        #expect(t.weakThemes(global: global) == ["skewer"])
        #expect(t.themes["skewer"]!.isResolved)
        #expect(t.themes["skewer"]!.performance! == 1400 - 500 + 500)
    }

    @Test func survivesSaving() throws {
        var t = SkillTracker()
        t.record(puzzleThemes: ["fork"], servedAs: "fork", puzzleRating: 1500, puzzleDeviation: 80, won: true, global: global)
        let data = try JSONEncoder().encode(t)
        #expect(try JSONDecoder().decode(SkillTracker.self, from: data) == t)
    }
}
