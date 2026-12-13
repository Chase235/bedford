import Game
import Testing

@Suite("Looking back through a game in progress")
struct LookBackTests {
    @Test("Back and forward step one move, and stepping past the last move is the game as it stands")
    func steps() {
        var look = LookBack(count: 6)
        look.back(count: 6)
        #expect(look.ply == 5)
        look.back(count: 6)
        #expect(look.shown(in: 6) == 4)
        look.forward(count: 6)
        #expect(look.ply == 5)
        look.forward(count: 6)
        #expect(look.isLive)
        look.forward(count: 6)
        #expect(look.isLive)
        look.toStart(count: 6)
        #expect(look.ply == 0)
        look.back(count: 6)
        #expect(look.ply == 0)
    }

    @Test("A jump shows any move, and a jump to the last move goes live")
    func jumps() {
        var look = LookBack(count: 10)
        look.show(3, count: 10)
        #expect(look.ply == 3)
        look.show(7, count: 10)
        #expect(look.ply == 7)
        look.show(10, count: 10)
        #expect(look.isLive)
        look.show(-4, count: 10)
        #expect(look.ply == 0)
        look.show(40, count: 10)
        #expect(look.isLive)
    }

    @Test("Going live returns to the game as it stands from anywhere")
    func returnsToLive() {
        var look = LookBack(count: 8)
        look.show(2, count: 8)
        look.goLive(count: 8)
        #expect(look.isLive)
        #expect(look.shown(in: 8) == 8)
        #expect(!look.hasMovedOn(count: 8))
    }

    @Test("A move that arrives while looking back keeps the board where it is and marks the game as moved on")
    func opponentMoves() {
        var look = LookBack(count: 8)
        look.show(4, count: 8)
        #expect(!look.hasMovedOn(count: 8))
        look.gameChanged(count: 9)
        #expect(look.ply == 4)
        #expect(look.hasMovedOn(count: 9))
        look.forward(count: 9)
        #expect(look.hasMovedOn(count: 9))
        look.goLive(count: 9)
        #expect(look.shown(in: 9) == 9)
        #expect(!look.hasMovedOn(count: 9))
        look.gameChanged(count: 10)
        look.back(count: 10)
        #expect(!look.hasMovedOn(count: 10))
    }

    @Test("A takeback past the move shown goes live, and one short of it keeps the place")
    func takebacks() {
        var look = LookBack(count: 8)
        look.show(7, count: 8)
        look.gameChanged(count: 7)
        #expect(look.isLive)
        look.show(3, count: 7)
        look.gameChanged(count: 6)
        #expect(look.ply == 3)
        #expect(!look.hasMovedOn(count: 6))
    }

    @Test("A touch on a piece while looking back goes live and makes no move")
    func pressWhileLookingBack() {
        var look = LookBack(count: 5)
        let live = look.press(count: 5)
        #expect(live)
        look.back(count: 5)
        let back = look.press(count: 5)
        #expect(!back)
        #expect(look.isLive)
        let again = look.press(count: 5)
        #expect(again)
    }
}
