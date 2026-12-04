import Foundation
import Testing
@testable import BedfordApp

@MainActor
@Suite("Words for what went wrong reach the player")
struct NoticeTests {
    @Test("A refusal from the rail is drawn in the rail's foot and goes on the next command")
    func refusalIsShown() async {
        let harness = Harness.make(populated: true)
        await harness.model.start()
        let outcome = await harness.model.openReview(of: "df01legl")
        guard case .refused(let words) = outcome else {
            Issue.record("Review opened with a game in progress")
            return
        }
        #expect(RailBuilder.foot(harness.model, now: harness.now).notes.contains(words))
        await harness.model.run(.toggleSound)
        #expect(harness.model.notice != words)
        #expect(!RailBuilder.foot(harness.model, now: harness.now).notes.contains(words))
    }
}

@MainActor
@Suite("A permit that ends while Watch is playing")
struct RenewalTests {
    private func playing() async -> Harness {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(await harness.model.openWatch(id: "a-timed") == .opened)
        await harness.model.watchPlay()
        return harness
    }

    private func finished(_ model: AppModel) -> Bool {
        guard let replay = model.replay else { return false }
        return replay.ply == replay.plyCount
    }

    @Test("Playback goes on after the deadline, however the stepping task and the deadline wake interleave", arguments: 0..<24)
    func resumes(round: Int) async {
        let harness = await playing()
        let model = harness.model
        // One jump past the five minute deadline wakes the stepping task and the deadline wake together.
        harness.clock.advance(by: .seconds(301 + round))
        await settle()
        for _ in 0..<400 where !finished(model) {
            harness.clock.advance(by: .seconds(120))
            await settle()
            // The test clock must not outrun the app by minutes: wait for the renewal a step set off.
            _ = await eventually { model.replaySession.map { $0.permit.isValid } ?? true }
        }
        _ = await eventually { model.replaySession?.isPlaying != true }
        #expect(model.replaySession != nil, "closed with: \(model.notice ?? "no words")")
        #expect(finished(model), "stopped at \(model.replay?.ply ?? -1) of \(model.replay?.plyCount ?? -1)")
        #expect(model.replaySession?.isPlaying == false)
    }

    @Test("In small steps the list is read ahead of the deadline, so the board never blanks and playing never stops")
    func neverBlanks() async {
        let harness = await playing()
        let model = harness.model
        var steps = 0
        while !finished(model), steps < 2000 {
            harness.clock.advance(by: .seconds(10))
            await settle()
            steps += 1
            #expect(model.replay != nil, "blank at step \(steps)")
            if !finished(model) { #expect(model.replaySession?.isPlaying == true, "paused at step \(steps)") }
            if model.replay == nil { break }
        }
        #expect(finished(model))
    }

    @Test("With the window showing and no game open, nothing is armed: the list timer keeps the list fresh")
    func nothingArmedWhenShowing() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.setWindowVisible(true)
        #expect(model.permitDeadlineTask == nil)
        #expect(await model.openWatch(id: "a-timed") == .opened)
        #expect(model.permitDeadlineTask != nil)
        model.closeReplayView()
        await model.withdrawEndedPermits()
        #expect(model.permitDeadlineTask == nil)
    }

    @Test("Hidden with no game open, the old list is noticed with no read, and showing the window reads at once")
    func hiddenReadsNothing() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.setWindowVisible(false)
        await model.refreshLibraryAccess()
        #expect(model.libraryRefusal == nil)
        let reads = harness.reads()
        #expect(await eventually { harness.clock.pendingDeadlines.contains { $0 > .seconds(299) && $0 <= .seconds(301) } })
        harness.clock.advance(by: .seconds(301))
        #expect(await eventually { model.libraryRefusal != nil })
        await settle()
        #expect(harness.reads() == reads)
        model.setWindowVisible(true)
        #expect(await eventually { harness.reads() > reads })
        #expect(await eventually { model.libraryRefusal == nil })
    }
}

@MainActor
@Suite("An evaluation never outlives its permit")
struct EvaluationDeadlineTests {
    @Test("After the early read, an evaluation asked under the old list still goes at that list's deadline")
    func goesAtItsOwnDeadline() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        guard model.services.evaluation != nil else { return }
        await model.requestEvaluation()
        guard let first = model.replaySession?.evaluationPermit else {
            Issue.record("No evaluation permit")
            return
        }
        let reads = harness.reads()
        // The early read comes 20 seconds before the list turns old. The evaluation's permit still stands after it.
        harness.clock.advance(by: .seconds(281))
        #expect(await eventually { harness.reads() > reads })
        await settle()
        #expect(model.replay != nil)
        // Past the old list's deadline the first permit is dead, and what is shown rests on a newer one or is gone.
        harness.clock.advance(by: .seconds(20))
        #expect(await eventually { model.replaySession?.evaluationPermit.map { $0.deadline != first.deadline } ?? true })
        #expect(!first.isValid)
        await settle()
        if model.replay?.evaluation != nil { #expect(model.replaySession?.evaluationPermit?.isValid == true) }
        #expect(model.surface == .review("df01legl"))
    }
}
