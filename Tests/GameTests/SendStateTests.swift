import FairPlay
import Game
import Lichess
import Rules
import Testing

// spec/04 "Placed, then sent": the send states table and the three rules under it.
@Suite("Send states")
struct SendStateTests {
    @Test("Placed: the board shows the light tint, and Return sends, Escape takes it back, and the piece can be picked up again")
    func placed() async throws {
        let r = rig()
        r.wire.feed(Lines.full(realTime: false))
        await r.seen.next()

        try await r.game.place(mv("e2e4"))
        let placed = await r.seen.next { $0.sendState == .placed }
        #expect(placed.placedMove == mv("e2e4"))
        #expect(placed.moves == [mv("e2e4")])
        #expect(placed.positions.count == 2)
        #expect(placed.kind == .correspondence)

        await r.game.takeBack()
        let back = await r.seen.next { $0.sendState == .none }
        #expect(back.placedMove == nil)
        #expect(back.positions.count == 1)

        try await r.game.place(mv("e2e4"))
        try await r.game.place(mv("d2d4"))
        let picked = await r.seen.next { $0.placedMove == mv("d2d4") }
        #expect(picked.sendState == .placed)
        #expect(picked.moves == [mv("d2d4")])
        #expect(r.wire.calls.isEmpty)

        try await r.game.send()
        #expect(r.wire.calls == ["move d2d4"])
        await r.game.close()
    }

    @Test("Sending: the marks hold and nothing else can be moved in this game")
    func sending() async throws {
        let r = rig()
        let gate = Gate()
        r.wire.onMove { _ in await gate.wait() }
        r.wire.feed(Lines.full())
        await r.seen.next()

        let task = Task { try await r.game.place(mv("e2e4")) }
        let held = await r.seen.next { $0.sendState == .sending }
        #expect(held.placedMove == mv("e2e4"))
        #expect(held.lastMove == mv("e2e4"))
        await #expect(throws: GameError.busy) { try await r.game.place(mv("d2d4")) }
        await #expect(throws: GameError.busy) { try await r.game.send() }
        #expect(r.wire.calls == ["move e2e4"])

        await gate.release()
        try await task.value
        await r.game.close()
    }

    @Test("Sent: the tint turns to the accent and the game waits for the opponent")
    func sent() async throws {
        let r = rig()
        r.wire.feed(Lines.full())
        await r.seen.next()

        try await r.game.place(mv("e2e4"))
        await r.seen.next { $0.sendState == .sending }
        r.wire.feed(Lines.state("e2e4"))
        let sent = await r.seen.next { $0.sendState == .sent }
        #expect(sent.placedMove == nil)
        #expect(sent.lastMove == mv("e2e4"))
        #expect(sent.positions.count == 2)

        r.wire.feed(Lines.state("e2e4 e7e5"))
        let reply = await r.seen.next { $0.moves.count == 2 }
        #expect(reply.sendState == .none)
        await r.game.close()
    }

    @Test("Refused: the piece goes home on the home spring and the status line gives the server's reason")
    func refused() async throws {
        let r = rig()
        r.wire.onMove { _ in throw LichessError.http(status: 400, message: "Piece on e2 cannot move to e5") }
        r.wire.feed(Lines.full())
        await r.seen.next()

        try await r.game.place(mv("e2e4"))
        let refused = await r.seen.next { if case .refused = $0.sendState { true } else { false } }
        #expect(refused.sendState == .refused(reason: "Piece on e2 cannot move to e5"))
        #expect(refused.positions.count == 1)
        #expect(refused.moves.isEmpty)
        #expect(refused.placedMove == nil)

        r.wire.onMove { _ in }
        try await r.game.place(mv("d2d4"))
        let again = await r.seen.next { $0.sendState == .sending }
        #expect(again.placedMove == mv("d2d4"))
        await r.game.close()
    }

    @Test("A request that fails without an answer reopens the game stream, and the stream's move list decides")
    func failedRequestIsSettledByTheStream() async throws {
        let r = rig()
        r.wire.onMove { _ in throw LichessError.transport("offline") }
        r.wire.feed(Lines.full())
        await r.seen.next()
        #expect(r.wire.opens == 1)

        try await r.game.place(mv("e2e4"))
        await r.seen.next { $0.sendState == .sending }
        #expect(await settle(r.wire.opens == 2))
        // The move did get through, and the new stream says so.
        r.wire.feed(Lines.full("e2e4"), on: 1)
        let sent = await r.seen.next { $0.sendState == .sent }
        #expect(sent.moves == [mv("e2e4")])

        // A second game where the move never arrived: the stream's list has no move, so it is refused and put back.
        let other = rig()
        other.wire.onMove { _ in throw LichessError.transport("offline") }
        other.wire.feed(Lines.full())
        await other.seen.next()
        try await other.game.place(mv("e2e4"))
        await other.seen.next { $0.sendState == .sending }
        #expect(await settle(other.wire.opens == 2))
        other.wire.feed(Lines.full(), on: 1)
        let lost = await other.seen.next { if case .refused = $0.sendState { true } else { false } }
        #expect(lost.positions.count == 1)
        #expect(lost.placedMove == nil)
        await r.game.close()
        await other.game.close()
    }

    @Test("If the position changes while a move is placed, the placed move is taken back and the status line says so")
    func positionChangeTakesThePlacedMoveBack() async throws {
        let r = rig()
        r.wire.feed(Lines.full(realTime: false))
        await r.seen.next()
        try await r.game.place(mv("e2e4"))
        await r.seen.next { $0.sendState == .placed }

        r.wire.feed(Lines.state("d2d4"))
        let changed = await r.seen.next { $0.moves == [mv("d2d4")] }
        #expect(changed.sendState == .none)
        #expect(changed.placedMove == nil)
        #expect(changed.notice == "The game changed, so your placed move was taken back.")
        #expect(r.wire.calls.isEmpty)

        r.wire.feed(Lines.state("d2d4 d7d5"))
        await r.seen.next { $0.moves.count == 2 }
        try await r.game.place(mv("g1f3"))
        await r.seen.next { $0.sendState == .placed }
        r.wire.feed(Lines.state("d2d4 d7d5", status: "draw"))
        let ended = await r.seen.next { $0.result != nil }
        #expect(ended.placedMove == nil)
        #expect(ended.notice != nil)
        await r.game.close()
    }

    @Test("A placed move does not survive quitting the app")
    func placedMoveDoesNotSurviveQuit() async throws {
        let r = rig()
        await primeLock(r.lock)
        r.wire.feed(Lines.full(realTime: false))
        await r.seen.next()
        try await r.game.place(mv("e2e4"))
        await r.seen.next { $0.sendState == .placed }
        #expect(isRefused(await probe(r.lock, position(after: "e2e4")), .gameInProgress))

        await r.game.close()
        #expect(await r.seen.waitForEnd())
        #expect(!r.seen.all.contains { $0.placedMove != nil && $0.sendState == .none })
        #expect(isGranted(await probe(r.lock, position(after: "e2e4"))))
        await #expect(throws: GameError.notAvailable) { try await r.game.send() }
        #expect(r.wire.calls.isEmpty)

        // A game opened again for the same id starts with nothing placed.
        let reopened = rig()
        reopened.wire.feed(Lines.full(realTime: false))
        let first = await reopened.seen.next()
        #expect(first.sendState == .none)
        #expect(first.placedMove == nil)
        await reopened.game.close()
    }

    @Test("A local game passes through the same send states")
    func localGameSendStates() async throws {
        let corr = LocalGame(start: .start, playerSide: .white, kind: .correspondence)
        let seen = Collector(corr.snapshots)
        await seen.next()
        try await corr.place(mv("e2e4"))
        try await corr.send()
        await seen.next { $0.sendState == .placed }
        await seen.next { $0.sendState == .sending }
        let sent = await seen.next { $0.sendState == .sent }
        #expect(sent.lastMove == mv("e2e4"))
        #expect(sent.placedMove == nil)

        let real = LocalGame(start: .start, playerSide: .white, kind: .realTime)
        let live = Collector(real.snapshots)
        await live.next()
        try await real.place(mv("e2e4"))
        let sending = await live.next { $0.sendState == .sending }
        #expect(sending.placedMove == mv("e2e4"))
        await live.next { $0.sendState == .sent }
        #expect(!live.all.contains { $0.sendState == .placed })
    }
}
