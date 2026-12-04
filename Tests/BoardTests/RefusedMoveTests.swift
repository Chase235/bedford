import AppKit
import Testing

@testable import Board

@MainActor
@Suite("A refused move")
struct RefusedMoveTests {
    @Test("A drop on a square the piece cannot reach is refused once")
    func illegalDrop() {
        let h = Harness()
        h.drag("g1", to: "g5")
        #expect(h.refusals == 1)
        #expect(h.made.isEmpty)
    }

    @Test("A legal drop, a drop back on the same square and a drop off the board are not refused")
    func quietDrops() {
        let h = Harness()
        h.drag("e2", to: "e4")
        #expect(h.refusals == 0 && h.made.count == 1)
        let again = Harness()
        again.drag("g1", to: "g1")
        #expect(again.refusals == 0)
        let off = Harness()
        off.press("g1")
        off.carry(to: CGPoint(x: -40, y: -40), from: off.center("g1"))
        off.view.pointerUp(at: CGPoint(x: -40, y: -40), time: off.time)
        #expect(off.refusals == 0)
    }

    @Test("A second click on a square the piece cannot reach is refused, and a click that only lets go is not")
    func secondClick() {
        let h = Harness()
        h.press("g1")
        h.view.pointerUp(at: h.center("g1"), time: h.time)
        h.press("g5")
        #expect(h.refusals == 1)
        #expect(h.view.selection == nil)

        let own = Harness()
        own.press("g1")
        own.view.pointerUp(at: own.center("g1"), time: own.time)
        own.press("g1")
        own.view.pointerUp(at: own.center("g1"), time: own.time)
        #expect(own.refusals == 0)

        let nothing = Harness()
        nothing.press("e4")
        #expect(nothing.refusals == 0)
    }

    @Test("Space on a square the held piece cannot reach is refused")
    func byKeyboard() {
        let h = Harness()
        h.view.steer(dx: 0, dy: 0)
        h.view.cursor = Harness.sq("g1")
        h.view.space()
        #expect(h.view.selection != nil)
        h.view.cursor = Harness.sq("g5")
        h.view.space()
        #expect(h.refusals == 1)
    }

    @Test("Out of turn in a correspondence game nothing is legal, so nothing is refused")
    func outOfTurn() {
        let h = Harness(kind: .correspondence, movable: .black)
        h.drag("g8", to: "g4")
        #expect(h.refusals == 0)
    }

    @Test("Every press on the board is told to the app")
    func presses() {
        let h = Harness()
        h.press("e2")
        h.view.pointerUp(at: h.center("e2"), time: h.time)
        #expect(h.presses == 1)
    }
}
