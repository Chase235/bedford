import AppKit
import Board
import FairPlay
import Foundation
import Lichess
import Review
import Rules
import Testing

@testable import BedfordApp

private func startEvent() -> LichessEvent {
    let text = """
    {"type":"gameStart","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
    """
    guard let event = try? JSONDecoder().decode(LichessEvent.self, from: Data(text.utf8)) else {
        fatalError("the recorded event no longer decodes")
    }
    return event
}

private func key(_ code: UInt16, _ characters: String = "") -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
    )!
}

@MainActor
@Suite("A game that starts while the list is being read")
struct ReadRaceTests {
    @Test("The lock stays closed when a game starts during a list read whose response lacks it")
    func eventDuringRead() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let record = stubLibrary().games[0].record
        if case .failure = await model.lock.viewingPermit(for: record, at: harness.now) {
            Issue.record("the lock was closed before any game started")
        }
        model.afterReadFetched = { await model.handle(startEvent()) }
        await model.readList(.refresh)
        #expect(model.list.games.contains { $0.id == "pm000000" })
        #expect(model.list.row("pm000000")?.isEnded != true)
        guard case .failure(let why) = await model.lock.viewingPermit(for: record, at: harness.now) else {
            Issue.record("Watch would open with a game in progress")
            return
        }
        #expect(why == .gameInProgress)
    }

    @Test("The permit read is not undone by an event that lands inside it")
    func eventDuringPermitRead() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.afterReadFetched = { await model.handle(startEvent()) }
        let outcome = await model.openWatch(id: "a-timed")
        #expect(outcome == .refused(Words.refusal(.gameInProgress, closing: "Watch")))
        #expect(model.replay == nil)
    }

    @Test("A game that started and finished during one read does not come back from the old response")
    func startedAndFinished() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.afterReadFetched = {
            await model.handle(startEvent())
            let finish = """
            {"type":"gameFinish","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"8/8/8/8/8/8/8/8 w - - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":30,"name":"mate"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":true,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":false,"winner":"white","compat":{"bot":false,"board":true}}}
            """
            if let event = try? JSONDecoder().decode(LichessEvent.self, from: Data(finish.utf8)) { await model.handle(event) }
        }
        await model.readList(.refresh)
        #expect(!model.list.games.contains { $0.id == "pm000000" })
    }

    @Test("A read is as old as its request, so a slow response does not make the list look newer")
    func learnedAtRequest() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let sent = model.clock.now()
        model.afterReadFetched = { harness.clock.advance(by: .seconds(40)) }
        await model.readList(.refresh)
        let read = model.listStatus.lastRead
        #expect(read.map { $0 >= sent && $0 < sent.advanced(by: .seconds(1)) } == true)
    }
}

@MainActor
@Suite("A replay held past the age of its list")
struct HeldPastAgeTests {
    @Test("A Watch held across 300 seconds renews after a read and does not close as stale")
    func watchSurvivesTheDeadline() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openWatch(id: "a-timed") == .opened)
        let reads = harness.reads()
        harness.clock.advance(by: .seconds(301))
        #expect(await eventually { harness.reads() > reads })
        await settle()
        #expect(model.surface == .watch("a-timed"))
        #expect(model.replay != nil)
        #expect(model.notice?.contains("out of date") != true)
        #expect(model.libraryRefusal == nil)
    }

    @Test("A Review left open for fifteen minutes is still open, one read a deadline")
    func reviewSurvivesManyDeadlines() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        for _ in 0..<3 {
            let reads = harness.reads()
            // The wake comes 20 seconds before the list turns old, so the new permit is taken while the old one stands.
            #expect(await eventually { harness.clock.pendingDeadlines.contains { $0 > .seconds(279) && $0 <= .seconds(281) } })
            harness.clock.advance(by: .seconds(281))
            #expect(await eventually { harness.reads() > reads })
            await settle()
            #expect(model.surface == .review("df01legl"))
            #expect(model.replay != nil)
        }
    }

    @Test("An evaluation whose list aged out is asked for again after the read")
    func evaluationRenews() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        guard model.services.evaluation != nil else { return }
        await model.requestEvaluation()
        let first = model.replaySession?.evaluationPermit
        #expect(first != nil)
        let reads = harness.reads()
        harness.clock.advance(by: .seconds(301))
        #expect(await eventually { harness.reads() > reads })
        _ = await eventually { model.replaySession?.evaluationPermit.map { $0.deadline != first?.deadline } ?? false }
        await settle()
        #expect(model.surface == .review("df01legl"))
        if let second = model.replaySession?.evaluationPermit, let first {
            #expect(second.deadline != first.deadline)
        }
    }
}

@MainActor
@Suite("The keyboard with no pointer")
struct KeyboardOnlyTests {
    @Test("Signed out, Sign in has the keyboard, Tab walks the three buttons, and Return signs in")
    func signedOut() async {
        let rig = await StageRig(
            signedIn: false, signIn: FakeSignIn(result: .failure(.failed("The sheet closed early."))))
        let stage = rig.stage
        let stops = stage.signedOut.focusStops
        #expect(stops.count == 3)
        #expect(rig.window.firstResponder === stops[0])
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stops[1])
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stops[2])
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stage.header.search)
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stage.rail)
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stage.rail.settingsButton)
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stops[0])
        stops[0].keyDown(with: key(36, "\r"))
        #expect(await eventually { rig.model.session == .signedOut(notice: "The sheet closed early.") })
    }

    @Test("In Watch, Tab reaches the speed slider after Play and the arrows set the speed")
    func sliderByKeyboard() async {
        let rig = await StageRig(populated: false, watch: "a-timed")
        let stage = rig.stage
        #expect(rig.model.surface == .watch("a-timed"))
        let stops = stage.record.foot.focusStops
        #expect(stops.last === stage.record.foot.slider)
        #expect(stops.firstIndex { $0 === stage.record.foot.transportButton } == stops.count - 2)
        #expect(rig.window.makeFirstResponder(stage.boardView))
        var reached = false
        for _ in 0..<12 {
            stage.moveFocus(backwards: false)
            if rig.window.firstResponder === stage.record.foot.slider { reached = true; break }
        }
        #expect(reached)
        let before = rig.model.replaySession?.speed
        (rig.window.firstResponder as? NSView)?.keyDown(with: key(124))
        #expect(await eventually { rig.model.replaySession?.speed != before })
    }
}
