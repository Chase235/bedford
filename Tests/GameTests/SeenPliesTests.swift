import Foundation
import Game
import Rules
import Testing

@MainActor
@Suite("Seen plies")
struct SeenPliesTests {
    private func defaults() -> UserDefaults {
        let name = "bedford.tests.seen." + UUID().uuidString
        let made = UserDefaults(suiteName: name)!
        made.removePersistentDomain(forName: name)
        return made
    }

    private func snapshot(_ sans: [String], side: Side, kind: GameKind = .correspondence) -> GameSnapshot {
        var positions = [Position.start]
        var moves: [Move] = []
        for san in sans {
            let move = positions.last!.move(san: san)!
            moves.append(move)
            positions.append(positions.last!.applying(move)!)
        }
        return GameSnapshot(
            id: "g1", kind: kind, positions: positions, moves: moves, playerSide: side, players: [:], lastMove: moves.last)
    }

    @Test("The last ply drawn is kept across launches, and games no longer listed are dropped")
    func persists() {
        let store = defaults()
        let seen = SeenPlies(defaults: store)
        seen.drew(3, in: "a")
        seen.drew(5, in: "b")
        let again = SeenPlies(defaults: store)
        #expect(again["a"] == 3 && again["b"] == 5 && again["c"] == nil)
        again.keep(only: ["b"])
        #expect(SeenPlies(defaults: store)["a"] == nil && SeenPlies(defaults: store)["b"] == 5)
    }

    @Test("The opponent's move is unseen until its ply is drawn")
    func arrival() throws {
        let game = snapshot(["e4", "e5", "Nf3", "Nc6"], side: .white)
        let arrival = try #require(game.unseenArrival(seen: nil))
        #expect(arrival.move == game.moves[3] && arrival.previous == game.moves[2] && arrival.before == game.positions[3])
        #expect(game.unseenArrival(seen: 3) == arrival)
        #expect(game.unseenArrival(seen: 4) == nil)
    }

    @Test("The player's own move, a placed move, a finished game and pass and play open at rest")
    func atRest() {
        #expect(snapshot(["e4", "e5", "Nf3"], side: .white).unseenArrival(seen: nil) == nil)
        #expect(snapshot(["e4", "e5"], side: .white, kind: .local).unseenArrival(seen: nil) == nil)
        #expect(snapshot([], side: .white).unseenArrival(seen: nil) == nil)
        var placed = snapshot(["e4", "e5"], side: .white)
        placed.placedMove = Move(uci: "g1f3")
        #expect(placed.unseenArrival(seen: nil) == nil)
        var over = snapshot(["e4", "e5"], side: .white)
        over.result = GameResult(outcome: .draw, reason: .agreement)
        #expect(over.unseenArrival(seen: nil) == nil)
    }
}
