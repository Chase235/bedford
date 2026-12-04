@testable import Game
import Rules
import Testing

@Suite("The clock's setting")
struct TimeControlTests {
    @Test("A real-time game carries its initial time and increment from the first message")
    func realTime() async throws {
        let r = rig()
        r.wire.feed(Lines.full())
        let first = await r.seen.next()
        #expect(first.timeControl == .realTime(initial: .seconds(300), increment: .zero))
        #expect(first.timeControl.basis == .seconds(300))
        await r.game.close()
    }

    @Test("A correspondence game carries its days per move")
    func correspondence() async throws {
        let r = rig()
        r.wire.feed(Lines.full(realTime: false))
        let first = await r.seen.next()
        #expect(first.timeControl == .correspondence(daysPerMove: 3))
        #expect(first.timeControl.basis == .seconds(3 * 86_400))
        await r.game.close()
    }

    @Test("The setting stays whatever the clocks do afterwards")
    func staysFixed() async throws {
        let r = rig()
        r.wire.feed(Lines.full())
        await r.seen.next()
        r.wire.feed(Lines.state("e2e4", wtime: 120_000, btime: 40_000))
        let later = await r.seen.next { $0.moves.count == 1 }
        #expect(later.timeControl == .realTime(initial: .seconds(300), increment: .zero))
        await r.game.close()
    }

    @Test("A local game has no clock setting", arguments: [GameKind.local, .realTime, .correspondence])
    func local(kind: GameKind) async throws {
        let game = LocalGame(start: .start, playerSide: .white, kind: kind)
        let seen = Collector(game.snapshots)
        let first = await seen.next()
        #expect(first.timeControl == .none)
        #expect(first.timeControl.basis == nil)
    }
}
