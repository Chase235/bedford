import Foundation
import Game
import Lichess
import Testing

@Suite("Words on a live game")
struct WordsStreamTests {
    @Test("Chat and opponent-gone lines come out on their own stream, in order, and end when the game closes")
    func wordsStream() async throws {
        let r = rig()
        r.wire.feed(Lines.fixture("game-gameFull"))
        await r.seen.next()
        r.wire.feed(Lines.fixture("game-chatLine"))
        r.wire.feed(Lines.fixture("game-opponentGone"))
        r.wire.feed(Lines.fixture("game-gameState"))
        await r.seen.next { $0.moves.count == 1 }
        await r.game.close()
        var got: [GameStreamEvent] = []
        for await event in r.game.words { got.append(event) }
        #expect(got == [Lines.fixture("game-chatLine"), Lines.fixture("game-opponentGone")])
        #expect(r.seen.all.count == 2)
    }

    @Test("A game that cannot go on ends its words with its snapshots")
    func endsWithTheGame() async throws {
        let r = rig()
        r.wire.feed(Lines.full(variant: "chess960"))
        var got = 0
        for await _ in r.game.words { got += 1 }
        #expect(got == 0)
        #expect(await r.game.unplayableReason != nil)
    }
}
