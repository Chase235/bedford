import Foundation
@testable import Journeys
import Review
import Testing

@Suite struct JournalTests {
    let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let monday = Date(timeIntervalSince1970: 1_797_000_000)
    let global = PuzzleRating(rating: 1500, deviation: 100, volatility: 0.06)

    func puzzle(_ id: String) throws -> Puzzle {
        try Puzzle(id: id, rating: 1400, deviation: 80, themes: ["fork"],
                   fen: "4k3/8/8/8/8/8/4P3/4K3 b - - 0 1", moves: ["e8d7", "e2e4"])
    }

    @Test func masteryNeedsFourOfFiveThenALaterDay() throws {
        var journal = Journal()
        let forks = Catalog.forks, knight = forks.steps[0]
        for (i, grade) in [Grade.good, .good, .again, .good].enumerated() {
            journal.recordDrill(try puzzle("p\(i)"), servedAs: "fork", step: knight, in: forks, grade: grade,
                                global: global, now: monday, calendar: utc)
        }
        #expect(!journal.progress(knight, in: forks).isPassed)
        journal.recordDrill(try puzzle("p4"), servedAs: "fork", step: knight, in: forks, grade: .good,
                            global: global, now: monday, calendar: utc)
        #expect(journal.progress(knight, in: forks).isPassed)
        journal.recordDrill(try puzzle("p5"), servedAs: "fork", step: knight, in: forks, grade: .good,
                            global: global, now: monday + 3600, calendar: utc)
        #expect(!journal.progress(knight, in: forks).isMastered)
        journal.recordDrill(try puzzle("p6"), servedAs: "fork", step: knight, in: forks, grade: .good,
                            global: global, now: monday + 86_400, calendar: utc)
        #expect(journal.progress(knight, in: forks).isMastered)
        #expect(journal.current(forks) == 1)
        #expect(journal.mastered(forks) == 1)
    }

    @Test func missesAndTheMasteringPuzzleGoToReview() throws {
        var journal = Journal()
        let forks = Catalog.forks, knight = forks.steps[0]
        journal.recordDrill(try puzzle("miss"), servedAs: "fork", step: knight, in: forks, grade: .again,
                            global: global, now: monday, calendar: utc)
        journal.recordDrill(try puzzle("clean"), servedAs: "fork", step: knight, in: forks, grade: .good,
                            global: global, now: monday, calendar: utc)
        #expect(journal.queue.items.keys.sorted() == ["miss"])
        #expect(journal.todaysReview(now: monday, calendar: utc).isEmpty)
        #expect(journal.todaysReview(now: monday + 5 * 3600, calendar: utc).map(\.id) == ["miss"])
    }

    @Test func threeJourneysAtOnce() {
        var journal = Journal()
        let started = [Catalog.moveSafety, Catalog.forks, Catalog.rookEndings, Catalog.matingNets].map { journal.start($0) }
        #expect(started == [true, true, true, false])
        journal.stop(Catalog.forks)
        let again = journal.start(Catalog.matingNets)
        #expect(again)
        #expect(journal.active == ["move-safety", "rook-endings", "mating-nets"])
    }

    @Test func reviewsCountAgainstTodaysCapOnly() {
        var journal = Journal()
        journal.recordReview("a", .good, now: monday, calendar: utc)
        journal.recordReview("b", .good, now: monday, calendar: utc)
        #expect(journal.doneToday(now: monday, calendar: utc) == 2)
        #expect(journal.doneToday(now: monday + 86_400, calendar: utc) == 0)
    }

    @Test func survivesARoundTrip() throws {
        var journal = Journal()
        journal.start(Catalog.forks)
        journal.recordDrill(try puzzle("x"), servedAs: "fork", step: Catalog.forks.steps[0], in: Catalog.forks,
                            grade: .hard, global: global, now: monday, calendar: utc)
        let data = try JSONEncoder().encode(journal)
        #expect(try JSONDecoder().decode(Journal.self, from: data) == journal)
    }
}

@Suite struct PlacementTests {
    @Test func tenProbesAcrossThePuzzleJourneys() throws {
        let set = try JourneyPuzzles.bundled()
        let probes = Placement.probes(level: .club, set: set)
        #expect(probes.count == Placement.count)
        #expect(Set(probes.map(\.puzzle)).count == probes.count)
        #expect(Dictionary(grouping: probes, by: \.journey).mapValues(\.count) == ["move-safety": 4, "forks": 3, "mating-nets": 3])
    }

    @Test func aJourneyBeginsAtItsFirstMiss() {
        let probes = [
            Placement.Probe(journey: "forks", step: 0, theme: "fork", puzzle: "a"),
            Placement.Probe(journey: "forks", step: 2, theme: "fork", puzzle: "b"),
            Placement.Probe(journey: "forks", step: 4, theme: "fork", puzzle: "c"),
            Placement.Probe(journey: "move-safety", step: 0, theme: "hangingPiece", puzzle: "d"),
            Placement.Probe(journey: "move-safety", step: 3, theme: "hangingPiece", puzzle: "e"),
        ]
        let joins = Placement.joins(results: [probes[0]: true, probes[1]: false, probes[2]: true, probes[3]: true, probes[4]: true])
        #expect(joins["forks"] == 2)
        #expect(joins["move-safety"] == 4)
        #expect(joins["rook-endings"] == 0)
    }

    @Test func placedStepsArePassedOverNotMastered() {
        var journal = Journal()
        journal.setOff(level: .club, joins: ["forks": 3], picks: [Catalog.forks], minutes: 10)
        #expect(journal.current(Catalog.forks) == 3)
        #expect(journal.mastered(Catalog.forks) == 0)
        #expect(journal.cap.minutes == 10)
        #expect(journal.active == ["forks"])
    }

    @Test func theJoinLineCountsInWords() {
        #expect(Counted.joinLine(steps: 7, join: 3) == "Seven steps, and you join at the fourth")
        #expect(Counted.joinLine(steps: 5, join: 0) == "Five steps, and you join at the first")
    }
}
