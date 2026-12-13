import Foundation
import Journeys
import Review
import Rules
import Testing

@testable import BedfordApp

@MainActor
private func ready() async -> AppModel {
    let harness = Harness.make(populated: false, signedIn: true, defaults: nil)
    await harness.model.start()
    return harness.model
}

@Suite @MainActor struct JourneysMacTests {
    @Test func theRouteOpensThePage() async {
        let model = await ready()
        await model.run(.showJourneys)
        #expect(model.railView == .journeys)
        #expect(model.surface == .overview)
        guard case .tiles(let items, _, let groups) = RailBuilder.overview(model, now: model.clock.now()) else {
            Issue.record("no tiles")
            return
        }
        #expect(groups.map(\.title) == ["All journeys"])
        #expect(items.map(\.title) == Catalog.all.map(\.name))
    }

    @Test func aFirstVisitStartsOnTheConceptAndStepsThrough() async {
        let model = await ready()
        await model.openStep(journey: "forks", index: 3)
        #expect(model.railView == .journeys)
        #expect(model.puzzles.lesson?.isConcept == true)
        #expect(model.puzzles.state?.statusLine.hasPrefix("The knight on d5 hits the king and the queen.") == true)
        #expect(model.lessonMeta == "step 4 of 7 · concept 1 of 3")
        await model.step(.forward)
        #expect(model.lessonMeta == "step 4 of 7 · concept 2 of 3")
        await model.step(.back)
        #expect(model.lessonMeta == "step 4 of 7 · concept 1 of 3")
        #expect(model.journeys.journal.active == ["forks"])
    }

    @Test func aDrillResultGoesToTheJournalAndLeavesTheRatingAlone() async throws {
        let model = await ready()
        await model.openStep(journey: "forks", index: 3)
        var lesson = try #require(model.puzzles.lesson)
        lesson.part = lesson.parts.firstIndex(of: .drill)!
        lesson.at = 0
        model.puzzles.lesson = lesson
        await model.advanceLesson()
        let run = try #require(model.puzzles.run)
        let before = model.puzzles.rating
        await model.puzzleMove(run.puzzle.record.moves[1].move)
        if model.puzzles.run?.phase == .solving { await model.showPuzzleAnswer() }
        #expect(model.puzzles.rating == before)
        #expect(model.puzzles.ledger.played.isEmpty)
        let step = Catalog.forks.steps[3]
        #expect(model.journeys.journal.progress(step, in: Catalog.forks).recent.count == 1)
    }

    @Test func theHintClimbsAndCostsTheCleanSolve() async throws {
        let model = await ready()
        await model.openStep(journey: "forks", index: 0)
        while model.puzzles.lesson?.isConcept == true { await model.advanceLesson() }
        let before = try #require(model.puzzles.state?.statusLine)
        model.lessonHint()
        let after = try #require(model.puzzles.state?.statusLine)
        #expect(after != before)
        #expect(model.puzzles.lesson?.rung != nil)
    }
}

@Suite @MainActor struct JourneysLeavingTests {
    @Test func puzzlesLeavesALessonForARatedPuzzle() async {
        let harness = Harness.make(populated: false, signedIn: true, defaults: nil)
        let model = harness.model
        await model.start()
        await model.openStep(journey: "forks", index: 3)
        await model.showPlace(.puzzles)?.value
        #expect(model.railView == .puzzles)
        #expect(model.puzzles.lesson == nil)
        #expect(model.lessonTitle == nil)
    }
}

@Suite @MainActor struct JourneysOpeningTests {
    @Test func aFirstVisitAsksForTheLevel() async {
        let harness = Harness.make(populated: false, signedIn: true, defaults: nil)
        let model = harness.model
        await model.start()
        await model.showJourneys()
        #expect(model.takeViewRequest() == .journeysOpening)
        #expect(model.journeys.opening == .level)
    }

    @Test func skippingTrustsTheLevelAndSettingOffStartsThePicks() async {
        let harness = Harness.make(populated: false, signedIn: true, defaults: nil)
        let model = harness.model
        await model.start()
        model.chooseLevel(.club)
        model.confirmLevel()
        model.skipPlacement()
        #expect(model.journeys.opening == .firstThree)
        model.journeys.draft.swap("rook-endings")
        model.journeys.draft.minutes = 10
        await model.setOffJourneys()
        #expect(model.journeys.journal.level == .club)
        #expect(model.journeys.journal.active.count == 3)
        #expect(!model.journeys.journal.active.contains("rook-endings"))
        #expect(model.journeys.journal.cap.minutes == 10)
        #expect(model.journeys.journal.current(Catalog.forks) == 3)
        #expect(!model.journeys.needsOpening)
    }

    @Test func placementRecordsTheFirstMoveAndLeavesTheRatingAlone() async throws {
        let harness = Harness.make(populated: false, signedIn: true, defaults: nil)
        let model = harness.model
        await model.start()
        model.chooseLevel(.developing)
        let before = model.puzzles.rating
        await model.startPlacement()
        let lesson = try #require(model.puzzles.lesson)
        #expect(lesson.probes.count == Placement.count)
        #expect(model.lessonMeta == "1 of 10")
        for _ in 0..<Placement.count {
            let run = try #require(model.puzzles.run)
            await model.puzzleMove(run.puzzle.record.moves[1].move)
            while let run = model.puzzles.run, run.phase == .solving, model.puzzles.wrongMove == nil {
                await model.puzzleMove(run.puzzle.record.moves[run.moves.count].move)
            }
            await model.advanceLesson()
        }
        #expect(model.journeys.opening == .firstThree)
        #expect(model.puzzles.rating == before)
        #expect(model.journeys.draft.joins["forks"] ?? 0 > 0)
    }
}

@Suite @MainActor struct JourneysChangeLevelTests {
    @Test func changingTheLevelStartsFromTheAnswersGivenAndReplacesThePicks() async {
        let harness = Harness.make(populated: false, signedIn: true, defaults: nil)
        let model = harness.model
        await model.start()
        #expect(!model.isAvailable(.journeysLevel))
        model.chooseLevel(.club)
        model.confirmLevel()
        model.skipPlacement()
        await model.setOffJourneys()
        #expect(model.isAvailable(.journeysLevel))
        await model.run(.journeysLevel)
        #expect(model.takeViewRequest() == .journeysOpening)
        #expect(model.journeys.draft.level == .club)
        #expect(model.journeys.draft.picks == model.journeys.journal.active)
        model.chooseLevel(.expert)
        model.confirmLevel()
        model.skipPlacement()
        await model.setOffJourneys()
        #expect(model.journeys.journal.level == .expert)
        #expect(model.journeys.journal.active == Level.expert.picks)
    }
}
