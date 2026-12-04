import FairPlay
import Foundation
import Lichess
import Review
import Rules
import Testing

@testable import BedfordApp

private func gameStarted() throws -> LichessEvent {
    try json(LichessEvent.self, """
    {"type":"gameStart","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
    """)
}

/// An evaluator that answers with the demo's recorded scores, counts what it is asked, and can be held shut. A held
/// question stands for a search that would go on: the cloud's request is shared, so only the pass can leave it.
private final class Recorder: Sendable {
    let asked = Journal()

    func cloud(holdingAfter free: Int = .max) -> CloudEvaluator {
        CloudEvaluator(fetch: { [asked] url in
            asked.add(url.absoluteString)
            if asked.entries.count > free { try await Task.sleep(for: .seconds(20)) }
            return DemoEvaluation.reply(for: url)
        })
    }
}

@MainActor
@Suite("Review depth")
struct ReviewDepthTests {
    private func opened(policy: LockPolicy = .absolute, cloud: CloudEvaluator? = nil) async throws -> Harness {
        let harness = Harness.make(policy: policy, populated: false, cloud: cloud)
        await harness.model.start()
        #expect(await harness.model.openReview(of: "df01legl") == .opened)
        return harness
    }

    @Test("Analyse asks about every position once, then shows accuracy in one line and the marks after the moves")
    func wholeGame() async throws {
        let recorder = Recorder()
        let harness = try await opened(cloud: recorder.cloud())
        let model = harness.model
        #expect(model.replay?.depth?.accuracy == nil)
        #expect(model.replay?.depth?.marks.isEmpty == true)
        #expect(recorder.asked.entries.isEmpty, "nothing is asked before the player asks")

        await model.run(.analyseGame)
        #expect(await eventually { model.replay?.depth?.accuracy != nil })
        // Fourteen positions, and the last is checkmate, which no evaluator is asked about.
        #expect(recorder.asked.entries.count == 13)
        #expect(Set(recorder.asked.entries).count == 13)
        let depth = try #require(model.replay?.depth)
        #expect(depth.accuracy == "Accuracy: White 98, Black 54")
        #expect(depth.marks == [8: "??", 10: "??"])
        #expect(depth.spoken == [8: "blunder", 10: "blunder"])
        #expect(!depth.isAnalysing)
        #expect(depth.progress == nil)
        let moves = try #require(model.replay?.moves)
        #expect(moves[3].black == "g6??")
        #expect(moves[4].black == "Bxd1??")
        #expect(moves[4].white == "Nxe5")
        let plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        #expect(plan.depth?.line == "Accuracy: White 98, Black 54")
    }

    @Test("Progress is words, Evaluate waits, and Stop ends the pass and leaves nothing")
    func progressAndStop() async throws {
        let recorder = Recorder()
        let harness = try await opened(cloud: recorder.cloud(holdingAfter: 3))
        let model = harness.model
        await model.run(.analyseGame)
        #expect(model.replay?.depth?.isAnalysing == true)
        #expect(await eventually { recorder.asked.entries.count == 4 })
        #expect(await eventually { model.replay?.depth?.progress == "Analysing, move 3 of 13." })
        #expect(model.command(.evaluate)?.isAvailable == false)
        #expect(model.command(.stopEvaluation)?.isAvailable == true)
        #expect(RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay).depth?.line == "Analysing, move 3 of 13.")

        let pass = try #require(model.replaySession?.depth.task)
        await model.run(.stopEvaluation)
        #expect(model.replay?.depth?.isAnalysing == false)
        #expect(model.replay?.depth?.line == nil)
        #expect(model.replay?.depth?.marks.isEmpty == true)
        await pass.value
        await settle()
        #expect(recorder.asked.entries.count == 4, "no position is asked about after Stop")
        #expect(model.command(.evaluate)?.isAvailable == true)
    }

    @Test("A game that starts during a pass ends it within 100 ms and removes what it showed")
    func gameStartEndsThePass() async throws {
        let recorder = Recorder()
        let harness = try await opened(policy: .lichess, cloud: recorder.cloud(holdingAfter: 3))
        let model = harness.model
        await model.run(.analyseGame)
        #expect(await eventually { recorder.asked.entries.count == 4 })
        #expect(await eventually { model.replay?.depth?.progress != nil })

        let pass = try #require(model.replaySession?.depth.task)
        let started = ContinuousClock.now
        await model.handle(try gameStarted())
        let depth = model.replay?.depth
        #expect(depth?.isAnalysing == false)
        #expect(depth?.progress == nil)
        #expect(depth?.accuracy == nil)
        #expect(depth?.marks.isEmpty == true)
        #expect(depth?.note == ReviewDepthWords.withdrawn)
        await pass.value
        if QuietRun.isOn { #expect(ContinuousClock.now - started < .milliseconds(100), "the pass left its question and ended") }
        await settle()
        #expect(recorder.asked.entries.count == 4, "no position is asked about after the game started")
        #expect(model.replaySession?.depth.task == nil)
        #expect(model.command(.nextMarked)?.isAvailable == false)
    }

    @Test("A game that starts after a pass removes the accuracy and every mark at once")
    func gameStartWithdrawsTheResult() async throws {
        let harness = try await opened(policy: .lichess)
        let model = harness.model
        await model.analyseGame()
        #expect(await eventually { model.replay?.depth?.accuracy != nil })
        #expect(model.replay?.moves[3].black == "g6??")

        let started = ContinuousClock.now
        await model.handle(try gameStarted())
        if QuietRun.isOn { #expect(ContinuousClock.now - started < .milliseconds(100)) }
        #expect(model.replay?.depth?.accuracy == nil)
        #expect(model.replay?.depth?.marks.isEmpty == true)
        #expect(model.replay?.depth?.markedPlies.isEmpty == true)
        #expect(model.replay?.moves[3].black == "g6")
        #expect(model.replay?.depth?.note == ReviewDepthWords.withdrawn)
        #expect(model.replaySession?.depth.result == nil)

        await model.analyseGame()
        #expect(model.replay?.depth?.isAnalysing != true || model.replay?.depth?.accuracy == nil)
        #expect(await eventually { model.replay?.depth?.note == "The analysis is closed while any of your games is in progress. It opens when none are. This keeps outside help away from your games." })
    }

    @Test("A result whose permit has ended draws nothing, even before anything withdraws it")
    func endedPermitDrawsNothing() async throws {
        let harness = try await opened(policy: .lichess)
        let model = harness.model
        await model.analyseGame()
        #expect(await eventually { model.replay?.depth?.accuracy != nil })
        let held = try #require(model.replaySession?.depth)
        #expect(held.state(plyCount: 13).accuracy != nil)
        await harness.lock.setBoardPosition(gameID: "elsewhere", position: .start)
        let after = held.state(plyCount: 13)
        #expect(after.accuracy == nil)
        #expect(after.marks.isEmpty)
    }

    @Test("Under the absolute rule a game that starts during a pass closes Review and ends the pass")
    func absoluteRule() async throws {
        let recorder = Recorder()
        let harness = try await opened(cloud: recorder.cloud(holdingAfter: 2))
        let model = harness.model
        await model.analyseGame()
        #expect(await eventually { recorder.asked.entries.count == 3 })
        let pass = try #require(model.replaySession?.depth.task)
        let started = ContinuousClock.now
        await model.handle(try gameStarted())
        #expect(model.replay == nil)
        #expect(model.replaySession == nil)
        await pass.value
        if QuietRun.isOn { #expect(ContinuousClock.now - started < .milliseconds(100)) }
        await settle()
        #expect(recorder.asked.entries.count == 3)
    }

    @Test("With a game in progress the pass cannot start, because Review does not open")
    func noPassBesideAGame() async throws {
        let recorder = Recorder()
        let harness = Harness.make(cloud: recorder.cloud())
        await harness.model.start()
        guard case .refused = await harness.model.openReview(of: "df01legl") else { Issue.record("Review opened"); return }
        await harness.model.analyseGame()
        await harness.model.run(.analyseGame)
        #expect(harness.model.command(.analyseGame)?.isAvailable == false)
        #expect(recorder.asked.entries.isEmpty)
        #expect(harness.model.replay == nil)
    }

    @Test("Next mistake and Previous mistake step to the marked moves and stop at the ends")
    func stepping() async throws {
        let harness = try await opened()
        let model = harness.model
        #expect(model.command(.previousMarked)?.isAvailable == false)
        await model.analyseGame()
        #expect(await eventually { model.replay?.depth?.accuracy != nil })
        #expect(model.replay?.ply == 13)
        #expect(model.command(.nextMarked)?.isAvailable == false)
        await model.run(.previousMarked)
        #expect(model.replay?.ply == 10)
        #expect(model.replay?.statusLine == "Review. Move 10 of 13. Blunder.")
        await model.run(.previousMarked)
        #expect(model.replay?.ply == 8)
        #expect(model.command(.previousMarked)?.isAvailable == false)
        await model.run(.previousMarked)
        #expect(model.replay?.ply == 8)
        await model.run(.nextMarked)
        #expect(model.replay?.ply == 10)
        #expect(model.replay?.depth?.accuracy != nil, "stepping keeps the result")
        #expect(model.replay?.moves[4].black == "Bxd1??")
    }

    @Test("The opening's name shows in Review and in Watch, and a game in play has no place for one")
    func openingName() async throws {
        let harness = try await opened()
        let model = harness.model
        #expect(await eventually { model.replay?.depth?.opening == "Philidor Defense" })
        let plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        #expect(plan.depth?.opening == "Philidor Defense")

        let watching = Harness.make(signedIn: false, isDemo: false)
        await watching.model.start()
        await watching.model.loadLibrary()
        #expect(await watching.model.openWatch(id: "a-timed") == .opened)
        #expect(watching.model.replay?.depth != nil)

        let playing = Harness.make()
        await playing.model.start()
        #expect(await playing.model.openGame(id: "dm1lowtm"))
        #expect(await eventually { playing.model.play != nil })
        let foot = RecordFootPlan.make(surface: playing.model.surface, play: playing.model.play, replay: playing.model.replay)
        #expect(foot.depth == nil)
        #expect(playing.model.replay == nil)
    }

    @Test("The three commands have titles and free keys")
    func commands() {
        #expect(CommandID.analyseGame.title == "Analyse the game")
        #expect(CommandID.nextMarked.title == "Next mistake")
        #expect(CommandID.previousMarked.title == "Previous mistake")
        #expect(CommandID.analyseGame.shortcut?.display == "Shift-Cmd-E")
        #expect(CommandID.nextMarked.shortcut?.display == "Option-Right")
        #expect(CommandID.previousMarked.shortcut?.display == "Option-Left")
    }

    @Test("The foot shows Analyse beside Evaluate in Review only, and it reads Stop while a pass runs")
    func foot() async throws {
        let recorder = Recorder()
        let harness = try await opened(cloud: recorder.cloud(holdingAfter: 1))
        let model = harness.model
        let view = RecordFootView(frame: CGRect(x: 0, y: 0, width: 280, height: 300))
        view.apply(RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay))
        view.layoutSubtreeIfNeeded()
        #expect(!view.analyseButton.isHidden)
        #expect(view.analyseButton.title == "Analyse")
        #expect(view.analyseButton.frame.minX > view.evaluateButton.frame.maxX)
        #expect(view.analyseButton.frame.maxX <= 280)
        #expect(view.focusStops.contains { $0 === view.analyseButton })

        await model.analyseGame()
        view.apply(RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay))
        #expect(view.analyseButton.title == "Stop")
        #expect(view.analyseButton.spokenTitle == "Stop the analysis")
        #expect(!view.evaluateButton.isOn)
        await model.stopAnalysis()

        var named = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        named.depth?.opening = "Philidor Defense"
        view.apply(named)
        let whole = view.height(forWidth: 280)
        view.isCompact = true
        #expect(view.height(forWidth: 280) < whole, "a short foot gives up the opening's name")
        view.isCompact = false

        view.apply(RecordFootPlan(mode: .watch, transport: nil))
        #expect(view.analyseButton.isHidden)
        view.apply(RecordFootPlan(mode: .play))
        #expect(view.analyseButton.isHidden)
    }
}
