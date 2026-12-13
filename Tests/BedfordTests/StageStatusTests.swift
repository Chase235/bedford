import AppKit
import Board
import Design
import Foundation
import Game
import Rules
import Testing

@testable import BedfordApp

/// A timer and a clock a test moves by hand.
@MainActor
final class ManualTime {
    var now = 0.0
    var timers: [(due: Double, id: Int, run: @MainActor () -> Void)] = []
    private var next = 0

    func schedule(_ delay: TimeInterval, _ run: @escaping @MainActor () -> Void) -> HoldGesture.Cancel {
        next += 1
        let id = next
        timers.append((now + delay, id, run))
        return { [weak self] in self?.timers.removeAll { $0.id == id } }
    }

    /// Moves time on and runs what came due.
    func advance(to time: Double) {
        now = time
        let due = timers.filter { $0.due <= time }.sorted { $0.due < $1.due }
        timers.removeAll { entry in due.contains { $0.id == entry.id } }
        for entry in due { entry.run() }
    }
}

@MainActor
@Suite("The hold")
struct StageHoldTests {
    private func gesture(_ time: ManualTime) -> HoldGesture {
        HoldGesture(duration: Motion.hold, now: { time.now }, schedule: { time.schedule($0, $1) })
    }

    @Test("A release before the full second does nothing")
    func early() {
        let time = ManualTime()
        let hold = gesture(time)
        hold.begin()
        time.advance(to: 0.99)
        hold.end()
        #expect(hold.completions == 0 && !hold.isHolding)
        time.advance(to: 2)
        #expect(hold.completions == 0)
    }

    @Test("A release at the full second completes it, once")
    func full() {
        let time = ManualTime()
        let hold = gesture(time)
        hold.begin()
        time.now = 1.0
        hold.end()
        #expect(hold.completions == 1)
        time.advance(to: 3)
        #expect(hold.completions == 1)
    }

    @Test("The timer completes a hold that is still down, and a timer that fires a hair early waits")
    func timer() {
        let time = ManualTime()
        let hold = gesture(time)
        hold.begin()
        time.now = 0.9999
        let early = time.timers.first!
        time.timers.removeAll()
        early.run()
        #expect(hold.completions == 0 && hold.isHolding)
        time.advance(to: 1.01)
        #expect(hold.completions == 1)
    }

    @Test("A button draws the hold as a fill that grows, and takes it away on release")
    func fill() {
        let time = ManualTime()
        var pressed = 0
        let button = StageButton(title: "Resign", hold: Motion.hold, gesture: gesture(time))
        button.frame = CGRect(x: 0, y: 0, width: 80, height: 22)
        button.onPress = { pressed += 1 }
        button.beginPress()
        #expect(button.isFilling)
        time.now = 0.5
        button.endPress()
        #expect(!button.isFilling && pressed == 0)
        button.beginPress()
        time.advance(to: 1.5)
        #expect(pressed == 1 && !button.isFilling)
    }

    @Test("A plain button answers on release")
    func plain() {
        var pressed = 0
        let button = StageButton(title: "Send")
        button.onPress = { pressed += 1 }
        button.beginPress()
        #expect(pressed == 0)
        button.endPress()
        #expect(pressed == 1)
    }
}

@MainActor
@Suite("The status line")
struct StageStatusTests {
    private func content(_ rig: StageRig, _ snap: GameSnapshot, typed: TypedMoveState = .empty) -> StatusLineView.Content {
        var play = rig.model.play!
        play.actions = Presenter.actions(for: snap)
        play.statusLine = Presenter.statusLine(snapshot: snap, typed: typed, viewing: nil, reviewNotice: nil)
        play.result = snap.result
        return rig.stage.statusContent(for: play)
    }

    @Test("A placed move offers Send and Take back, and a real-time one only Take back")
    func placed() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let move = position("e4 c5").move(san: "Nf3")!
        let snap = snapshot("e4 c5", sendState: .placed, placed: move)
        let shown = content(rig, snap)
        #expect(shown.actions.map(\.title) == ["Send", "Take back move"])
        #expect(shown.text == "Nf3 placed. Return sends, Escape takes it back.")
        #expect(shown.actions.allSatisfy { $0.hold == nil })
        let live = content(rig, snapshot("e4 c5", kind: .realTime, sendState: .placed, placed: move))
        #expect(live.actions.map(\.title) == ["Take back move"])
    }

    @Test("A draw offer offers Accept, which is held, and Decline")
    func draw() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let shown = content(rig, snapshot("e4 c5", offers: PendingOffers(drawOfferedBy: .black)))
        #expect(shown.actions.map(\.title) == ["Accept draw", "Decline draw"])
        #expect(shown.actions[0].hold == Motion.hold && shown.actions[1].hold == nil)
        #expect(shown.text == "Draw offered.")
    }

    @Test("A takeback offer offers Accept and Decline, plain")
    func takeback() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let shown = content(rig, snapshot("e4 c5", offers: PendingOffers(takebackProposedBy: .black)))
        #expect(shown.actions.map(\.title) == ["Accept takeback", "Decline takeback"])
        #expect(shown.actions.allSatisfy { $0.hold == nil })
    }

    @Test("At rest the line has no buttons, and an ended game has a result and none")
    func rest() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        #expect(content(rig, snapshot("e4 c5")).actions.isEmpty)
        let ended = content(rig, snapshot("e4 c5", result: GameResult(outcome: .win(.white), reason: .resignation)))
        #expect(ended.actions.isEmpty && ended.isResult)
        #expect(ended.text == "Black resigned. White wins.")
    }

    @Test("Resigning asks first, with a held button and Cancel, and Escape cancels")
    func resignAsks() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.stage.run(.resign)
        #expect(rig.stage.statusLine.content.actions.map(\.title) == ["Resign", "Cancel"])
        #expect(rig.stage.statusLine.content.actions[0].hold == Motion.hold)
        #expect(rig.stage.statusLine.content.text.hasPrefix("Resign the game?"))
        rig.stage.handleEscape()
        #expect(rig.stage.statusLine.content.actions.isEmpty)
    }

    @Test("The buttons are in Tab order from the board and back to it")
    func tabOrder() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.stage.run(.resign)
        let buttons = rig.stage.statusLine.buttons
        #expect(rig.stage.boardView.nextKeyView === buttons[0])
        #expect(buttons[0].nextKeyView === buttons[1])
        let foot = rig.stage.record.foot.buttons.filter { !$0.isHidden && $0.isOn }
        #expect(!foot.isEmpty)
        #expect(buttons[1].nextKeyView === rig.stage.record.foot.focusStops.first)
        #expect(foot.contains { $0.nextKeyView === rig.stage.boardView })
        #expect(buttons.allSatisfy { $0.acceptsFirstResponder })
    }

    @Test("The status line is a live region that announces a change and reads sensibly")
    func live() {
        let line = StatusLineView(frame: CGRect(x: 0, y: 0, width: 400, height: 24))
        line.apply(.init(text: "Your move"))
        line.apply(.init(text: "Check"))
        #expect(line.announcements == ["Check"])
        #expect(line.accessibilityRole() == .staticText)
        #expect(line.accessibilityLabel() == "Status")
        #expect(line.accessibilityValue() as? String == "Check")
        line.apply(.init(text: "Check"))
        #expect(line.announcements == ["Check"])
    }

    @Test("A button outlives a change to another action, so a hold or the focus on it is kept")
    func buttonsKeptByID() throws {
        let line = StatusLineView(frame: CGRect(x: 0, y: 0, width: 400, height: 24))
        let resign = StatusLineView.Action(id: "resign", title: "Resign", hold: 1)
        line.apply(.init(text: "Your move", actions: [resign]))
        let held = try #require(line.buttons.first)
        line.apply(.init(text: "Your move", actions: [StatusLineView.Action(id: "draw", title: "Accept draw"), resign]))
        #expect(line.buttons.count == 2 && line.buttons[1] === held && held.superview === line)
        let offered = line.buttons[0]
        line.apply(.init(text: "Your move", actions: [StatusLineView.Action(id: "draw", title: "Decline", isEnabled: false), resign]))
        #expect(line.buttons[0] === offered && offered.title == "Decline" && !offered.isEnabled)
        line.apply(.init(text: "Your move", actions: [resign]))
        #expect(line.buttons.count == 1 && line.buttons[0] === held && offered.superview == nil)
    }

    @Test("A strip reads as a player: name, rating, clock, whose move")
    func stripReads() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let label = rig.stage.bottomStrip.accessibilityLabel() ?? ""
        #expect(label.contains("White player") && label.contains("demo") && label.contains("clock") && label.contains("to move"))
        #expect(rig.stage.topStrip.accessibilityRole() == .group)
    }
}

@MainActor
@Suite struct StatusFitTests {
    private func fit(_ text: String, room: Int) -> String {
        StatusLineView.fitted(text, room: CGFloat(room)) { CGFloat($0.count) }
    }

    @Test func aLineWithRoomIsWhole() {
        #expect(fit("3 beta moves. Escape clears them.", room: 40) == "3 beta moves. Escape clears them.")
    }

    @Test func aLongLineShowsItsFirstSentence() {
        #expect(fit("3 beta moves. Return sends 8. Qd2. Escape clears them.", room: 20) == "3 beta moves.")
        #expect(fit("Resign the game? Hold the button or Return for one second.", room: 20) == "Resign the game?")
    }

    @Test func aStopAfterADigitEndsNothing() {
        #expect(fit("Premove Nf3. Escape clears.", room: 10) == "Premove Nf3. Escape clears.")
        #expect(fit("Return sends 12... Nf6. Escape clears it.", room: 10) == "Return sends 12... Nf6. Escape clears it.")
    }
}
