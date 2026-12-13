import Review
import Testing

@testable import Journeys

struct PracticePickerTests {
    @Test func offsetMovesOnlyAtTheEndOfABlock() {
        var c = DifficultyControl()
        for _ in 0..<4 { c.record(firstTryWon: true) }
        #expect(c.offset == 250)
        c.record(firstTryWon: true)
        #expect(c.offset == 200)
    }

    @Test func offsetHoldsInsideTheBand() {
        var c = DifficultyControl()
        for won in [true, true, true, true, false] { c.record(firstTryWon: won) }
        #expect(c.offset == 250)
        for won in [true, true, false, true, false] { c.record(firstTryWon: won) }
        #expect(c.offset == 300)
        #expect(c.firstTries == 10 && c.firstTryWins == 7)
    }

    @Test func offsetStaysInRange() {
        var c = DifficultyControl()
        for _ in 0..<200 { c.record(firstTryWon: true) }
        #expect(c.offset == -200)
    }

    @Test func confusableThemesSitTogether() {
        #expect(Confusable.interleaved(["pin", "fork", "skewer"]) == ["pin", "skewer", "fork"])
        #expect(PracticePicker.theme(forStep: 1, of: ["pin", "fork", "skewer"]) == "skewer")
        #expect(PracticePicker.theme(forStep: 3, of: ["pin", "fork", "skewer"]) == "pin")
    }

    @Test func windowMatchesLichess() {
        #expect(PracticePicker.window(around: 1500) == 100)
        #expect(PracticePicker.window(around: 1900) == 200)
    }

    @Test func picksClosestUnseenWithTheTheme() throws {
        let set = try PuzzleSet.bundled()
        let picker = PracticePicker(entries: set.entries)
        let target = 1400.0
        let first = try #require(picker.next(theme: "fork", target: target, seen: []))
        #expect(first.themeList.contains("fork"))
        let second = try #require(picker.next(theme: "fork", target: target, seen: [first.id]))
        #expect(second.id != first.id)
        #expect(abs(Double(second.rating) - target) >= abs(Double(first.rating) - target))
    }

    @Test func targetSitsBelowStrength() {
        let global = PuzzleRating(rating: 1600, deviation: 80, volatility: 0.06)
        #expect(PracticePicker.target(theme: "fork", tracker: SkillTracker(), global: global, control: DifficultyControl()) == 1350)
    }
}
