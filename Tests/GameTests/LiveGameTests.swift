import FairPlay
import Foundation
import Game
import Lichess
import Rules
import Testing

@Suite("Live game")
struct LiveGameTests {
    @Test("Recorded stream lines are read: the full game, a state and the lines that change nothing")
    func recordedLines() async throws {
        let r = rig()
        r.wire.feed(Lines.fixture("game-gameFull"))
        let first = await r.seen.next()
        #expect(first.id == "qP8XaFtN")
        #expect(first.kind == .realTime)
        #expect(first.players[.white] == PlayerInfo(name: "Kenneth", rating: 566, title: nil))
        #expect(first.players[.black]?.name == "Salma")
        #expect(first.isAbortable)
        r.wire.feed(Lines.fixture("game-chatLine"))
        r.wire.feed(Lines.fixture("game-opponentGone"))
        r.wire.feed(Lines.fixture("game-gameState"))
        let next = await r.seen.next { $0.moves.count == 1 }
        #expect(next.moves == [mv("e2e4")])
        #expect(r.seen.all.count == 2)
        await r.game.close()
    }

    @Test("The server's move list replaces the game's own line when the stream disagrees with a drawn move")
    func streamDisagrees() async throws {
        let r = rig()
        let gate = Gate()
        r.wire.onMove { _ in await gate.wait() }
        r.wire.feed(Lines.full())
        await r.seen.next()
        let task = Task { try await r.game.place(mv("e2e4")) }
        await r.seen.next { $0.sendState == .sending }

        r.wire.feed(Lines.state("e2e3"))
        let truth = await r.seen.next { $0.moves == [mv("e2e3")] }
        #expect(truth.sendState == .none)
        #expect(truth.placedMove == nil)
        #expect(truth.positions.last == position(after: "e2e3"))
        #expect(truth.notice == "The game changed, so your move was not sent.")
        await gate.release()
        try await task.value
        let after = r.seen.all.last!
        #expect(after.moves == [mv("e2e3")])
        await r.game.close()
    }

    @Test("Castling arrives as e1g1 and as e1h1 and both are read as the king's step")
    func castling() async throws {
        let prefix = "e2e4 e7e5 g1f3 b8c6 f1c4 g8f6"
        for form in ["e1g1", "e1h1"] {
            let r = rig()
            r.wire.feed(Lines.full("\(prefix) \(form)"))
            let snap = await r.seen.next()
            #expect(snap.lastMove == mv("e1g1"))
            #expect(snap.current.piece(at: Square(name: "g1")!) == Piece(kind: .king, side: .white))
            #expect(snap.current.piece(at: Square(name: "f1")!) == Piece(kind: .rook, side: .white))
            await r.game.close()
        }
    }

    @Test("A promotion is read and the new queen stands on the square")
    func promotion() async throws {
        let r = rig()
        r.wire.feed(Lines.full("a7a8q", fen: "8/P6k/8/8/8/8/8/K7 w - - 0 1"))
        let snap = await r.seen.next()
        #expect(snap.lastMove == Move(from: Square(name: "a7")!, to: Square(name: "a8")!, promotion: .queen))
        #expect(snap.current.piece(at: Square(name: "a8")!) == Piece(kind: .queen, side: .white))
        await r.game.close()
    }

    @Test("An en passant capture is read, and the taken pawn is counted")
    func enPassant() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 a7a6 e4e5 d7d5 e5d6"))
        let snap = await r.seen.next()
        #expect(snap.current.piece(at: Square(name: "d5")!) == nil)
        #expect(snap.taken(by: .white) == [.pawn])
        #expect(snap.taken(by: .black).isEmpty)
        #expect(snap.materialLead(for: .white) == 1)
        await r.game.close()
    }

    @Test("Taken pieces and the material lead come from the move list")
    func material() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 e7e5 g1f3 b8c6 f3e5 c6e5"))
        let snap = await r.seen.next()
        #expect(snap.taken(by: .white) == [.pawn])
        #expect(snap.taken(by: .black) == [.knight])
        #expect(snap.materialLead(for: .white) == -2)
        #expect(snap.materialLead(for: .black) == 2)

        let more = rig()
        more.wire.feed(Lines.full("e2e4 d7d5 e4d5 d8d5 b1c3 d5e5 c3e4 e5e4"))
        let deep = await more.seen.next()
        #expect(deep.taken(by: .black) == [.knight, .pawn])
        #expect(deep.taken(by: .white) == [.pawn])
        #expect(deep.materialLead(for: .white) == -3)
        await r.game.close()
        await more.game.close()
    }

    @Test("A premove is held, played the instant it is legal and dropped if it is not")
    func premove() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4"))
        await r.seen.next()
        await r.game.premove(mv("d2d4"))
        let held = await r.seen.next { $0.premove == mv("d2d4") }
        #expect(held.sendState == .none)
        #expect(r.wire.calls.isEmpty)

        r.wire.feed(Lines.state("e2e4 e7e5"))
        let played = await r.seen.next { $0.sendState == .sending }
        #expect(played.premove == nil)
        #expect(played.moves.last == mv("d2d4"))
        #expect(r.wire.calls == ["move d2d4"])
        await r.game.close()

        let dropped = rig(side: .black)
        dropped.wire.feed(Lines.full("e2e4 e7e5"))
        await dropped.seen.next()
        await dropped.game.premove(mv("e5d4"))
        await dropped.seen.next { $0.premove == mv("e5d4") }
        dropped.wire.feed(Lines.state("e2e4 e7e5 g1f3"))
        let gone = await dropped.seen.next { $0.moves.count == 3 }
        #expect(gone.premove == nil)
        #expect(gone.sendState == .none)
        #expect(dropped.wire.calls.isEmpty)
        await dropped.game.close()
    }

    @Test("There is no premove in correspondence, and none on the player's own turn")
    func noPremove() async throws {
        let corr = rig()
        corr.wire.feed(Lines.full("e2e4", realTime: false))
        await corr.seen.next()
        await corr.game.premove(mv("d2d4"))
        corr.wire.feed(Lines.state("e2e4"))
        await corr.seen.next { $0.moves.count == 1 }
        #expect(corr.seen.all.count == 2)
        #expect(corr.seen.all.allSatisfy { $0.premove == nil })

        let turn = rig()
        turn.wire.feed(Lines.full())
        await turn.seen.next()
        await turn.game.premove(mv("d2d4"))
        turn.wire.feed(Lines.state(""))
        await turn.seen.next()
        #expect(turn.seen.all.count == 2)
        #expect(turn.seen.all.allSatisfy { $0.premove == nil })
        await corr.game.close()
        await turn.game.close()
    }

    @Test("A second device moving while a move is placed takes the placed move back")
    func secondDevice() async throws {
        let r = rig()
        r.wire.feed(Lines.full(realTime: false))
        await r.seen.next()
        try await r.game.place(mv("g1f3"))
        await r.seen.next { $0.sendState == .placed }
        r.wire.feed(Lines.state("e2e4"))
        let snap = await r.seen.next { $0.moves == [mv("e2e4")] }
        #expect(snap.placedMove == nil)
        #expect(snap.notice != nil)
        #expect(r.wire.calls.isEmpty)
        await r.game.close()
    }

    @Test("A takeback that shortens the move list replaces the line")
    func takebackShortens() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 e7e5"))
        await r.seen.next()
        r.wire.feed(Lines.state("e2e4", btakeback: true))
        let snap = await r.seen.next { $0.moves.count == 1 }
        #expect(snap.offers.takebackProposedBy == .black)
        await r.game.close()
    }

    @Test("Offers come from the stream's flags and the calls go to the wire")
    func offers() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 e7e5", wdraw: true, btakeback: true))
        let snap = await r.seen.next()
        #expect(snap.offers == PendingOffers(drawOfferedBy: .white, takebackProposedBy: .black))
        try await r.game.offerDraw()
        try await r.game.answerOffer(.draw, accept: false)
        try await r.game.answerOffer(.takeback, accept: true)
        try await r.game.askTakeback()
        try await r.game.resign()
        try await r.game.abort()
        #expect(r.wire.calls == ["draw yes", "draw no", "takeback yes", "takeback yes", "resign", "abort"])
        r.wire.feed(Lines.state("e2e4 e7e5"))
        let cleared = await r.seen.next { $0.offers == PendingOffers() }
        #expect(cleared.offers.drawOfferedBy == nil)
        await r.game.close()
    }

    @Test("Another variant ends the source with a reason and tells the lock nothing")
    func otherVariant() async throws {
        let r = rig()
        await primeLock(r.lock)
        r.wire.feed(Lines.full(variant: "crazyhouse"))
        #expect(await r.seen.waitForEnd())
        #expect(await r.game.unplayableReason == "Bedford plays standard chess only. Open this game on lichess.org.")
        #expect(r.seen.all.isEmpty)
        #expect(isGranted(await probe(r.lock, position(after: "d2d4"))))
        await #expect(throws: GameError.notAvailable) { try await r.game.resign() }
        await r.game.close()
    }

    @Test("A stream refused as not playable ends the source with a reason")
    func refusedStream() async throws {
        let r = rig()
        r.wire.finish(throwing: LichessError.http(status: 400, message: "This game cannot be played with the Board API."))
        #expect(await r.seen.waitForEnd())
        #expect(await r.game.unplayableReason == "Bedford cannot play this game. Open it on lichess.org.")
        await r.game.close()

        let missing = rig()
        missing.wire.finish(throwing: LichessError.http(status: 404, message: nil))
        #expect(await missing.seen.waitForEnd())
        #expect(await missing.game.unplayableReason == "Lichess has no such game. Press Cmd-R to read the list again.")
        await missing.game.close()
    }

    @Test("A move the rules cannot read ends the source rather than showing a wrong board")
    func unreadableLine() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e5"))
        #expect(await r.seen.waitForEnd())
        #expect(await r.game.unplayableReason == "Bedford could not read this game's moves.")
        await r.game.close()
    }

    @Test("Moves that are not legal or not the player's turn are turned away before anything is sent")
    func turnedAway() async throws {
        let r = rig()
        r.wire.feed(Lines.full())
        await r.seen.next()
        await #expect(throws: GameError.illegalMove) { try await r.game.place(mv("e2e5")) }
        r.wire.feed(Lines.state("e2e4"))
        await r.seen.next { $0.moves.count == 1 }
        await #expect(throws: GameError.notYourTurn) { try await r.game.place(mv("d2d4")) }
        await #expect(throws: GameError.nothingPlaced) { try await r.game.send() }
        #expect(r.wire.calls.isEmpty)
        await r.game.close()
    }

    @Test("A move refused as rate limited or signed out is shown in plain words")
    func refusedWithoutServerWords() async throws {
        let r = rig()
        r.wire.onMove { _ in throw LichessError.rateLimited(retryAfter: .seconds(60)) }
        r.wire.feed(Lines.full())
        await r.seen.next()
        try await r.game.place(mv("e2e4"))
        let snap = await r.seen.next { if case .refused = $0.sendState { true } else { false } }
        #expect(snap.sendState == .refused(reason: "Lichess asked Bedford to wait. Try again soon."))
        await r.game.close()
    }
}

@Suite("Clocks")
struct ClockTests {
    @Test("Before both sides have moved no clock runs, and after they have the side to move counts down")
    func realTimeClocks() async throws {
        let t0 = ContinuousClock.now
        let stamp = Box(t0)
        let r = rig(now: { stamp.value })
        r.wire.feed(Lines.full(wtime: 300_000, btime: 300_000))
        let start = await r.seen.next()
        #expect(start.whiteClock == ClockReading(remaining: .seconds(300), learnedAt: t0))
        #expect(start.clockRunsFor == nil)
        #expect(start.remaining(for: .white, at: t0 + .seconds(20)) == .seconds(300))

        stamp.value = t0 + .seconds(5)
        r.wire.feed(Lines.state("e2e4", wtime: 298_000, btime: 300_000))
        let one = await r.seen.next { $0.moves.count == 1 }
        #expect(one.clockRunsFor == nil)
        #expect(one.remaining(for: .black, at: t0 + .seconds(30)) == .seconds(300))

        stamp.value = t0 + .seconds(10)
        r.wire.feed(Lines.state("e2e4 e7e5", wtime: 298_000, btime: 297_500))
        let two = await r.seen.next { $0.moves.count == 2 }
        #expect(two.clockRunsFor == .white)
        #expect(two.whiteClock?.learnedAt == t0 + .seconds(10))
        #expect(two.remaining(for: .white, at: t0 + .seconds(14)) == .seconds(294))
        #expect(two.remaining(for: .black, at: t0 + .seconds(14)) == .milliseconds(297_500))
        #expect(two.remaining(for: .white, at: t0 + .seconds(900)) == .zero)
        await r.game.close()
    }

    @Test("A move being sent does not stop the clock of the side that is still on the move")
    func clockWhileSending() async throws {
        let t0 = ContinuousClock.now
        let r = rig(now: { t0 })
        let gate = Gate()
        r.wire.onMove { _ in await gate.wait() }
        r.wire.feed(Lines.full("e2e4 e7e5"))
        await r.seen.next()
        let task = Task { try await r.game.place(mv("g1f3")) }
        let sending = await r.seen.next { $0.sendState == .sending }
        #expect(sending.clockRunsFor == .white)
        await gate.release()
        try await task.value
        await r.game.close()
    }

    @Test("Correspondence time comes from the list's seconds left when the app supplies it")
    func correspondenceClock() async throws {
        let t0 = ContinuousClock.now
        let r = rig(now: { t0 })
        let listed = t0 - .seconds(30)
        r.wire.feed(Lines.full(realTime: false, wtime: 172_800_000, btime: 259_200_000))
        await r.seen.next()
        await r.game.supplySecondsLeft(86_400, readAt: listed)
        r.wire.feed(Lines.state("", wtime: 172_800_000, btime: 259_200_000))
        let snap = await r.seen.next()
        #expect(snap.kind == .correspondence)
        #expect(snap.whiteClock == ClockReading(remaining: .seconds(86_400), learnedAt: listed))
        #expect(snap.blackClock == ClockReading(remaining: .seconds(259_200), learnedAt: t0))
        #expect(snap.clockRunsFor == .white)
        #expect(snap.remaining(for: .white, at: t0) == .seconds(86_400 - 30))

        r.wire.feed(Lines.state("e2e4", wtime: 100_000_000, btime: 259_200_000))
        let after = await r.seen.next { $0.moves.count == 1 }
        #expect(after.whiteClock?.remaining == .milliseconds(100_000_000))
        await r.game.close()
    }

    @Test("A correspondence game with no limit has no clock")
    func unlimited() async throws {
        let r = rig()
        r.wire.feed(Lines.full(realTime: false, wtime: Int(Int32.max), btime: Int(Int32.max)))
        let snap = await r.seen.next()
        #expect(snap.whiteClock == nil)
        #expect(snap.blackClock == nil)
        #expect(snap.remaining(for: .white, at: .now) == nil)
        await r.game.close()
    }
}

@Suite("The lock")
struct LockTellingTests {
    @Test("The lock's permit is invalid at once when a game's first state arrives")
    func firstStateEndsPermit() async throws {
        let lock = FairPlayLock(policy: .lichess)
        await lock.update(.known(games: [], truncated: false), at: .now)
        let record = try GameRecord(tags: [:], start: .start, moves: [])
        guard case .success(let permit) = await lock.evaluationPermit(for: .start, in: record, at: .now) else {
            Issue.record("no permit before the game")
            return
        }
        #expect(permit.isValid)

        let wire = FakeWire()
        let game = LichessGame(gameID: "qP8XaFtN", wire: wire, lock: lock, playerSide: .white)
        let seen = Collector(game.snapshots)
        wire.feed(Lines.full())
        await seen.next()
        #expect(!permit.isValid)
        await game.close()
    }

    @Test("The lock is told of every position, a placed one included, and cleared on close")
    func lockIsTold() async throws {
        let r = rig()
        await primeLock(r.lock)
        let afterD4 = position(after: "d2d4")
        #expect(isGranted(await probe(r.lock, .start)))

        r.wire.feed(Lines.full(realTime: false))
        await r.seen.next()
        #expect(isRefused(await probe(r.lock, .start), .gameInProgress))
        #expect(isGranted(await probe(r.lock, afterD4)))

        r.wire.feed(Lines.state("e2e4 e7e5"))
        await r.seen.next { $0.moves.count == 2 }
        #expect(isRefused(await probe(r.lock, position(after: "e2e4 e7e5")), .gameInProgress))

        try await r.game.place(mv("g1f3"))
        await r.seen.next { $0.sendState == .placed }
        #expect(isRefused(await probe(r.lock, position(after: "e2e4 e7e5 g1f3")), .gameInProgress))

        await r.game.takeBack()
        await r.seen.next { $0.sendState == .none }
        #expect(isRefused(await probe(r.lock, position(after: "e2e4 e7e5")), .gameInProgress))
        #expect(isGranted(await probe(r.lock, position(after: "e2e4 e7e5 g1f3"))))

        await r.game.close()
        #expect(isGranted(await probe(r.lock, position(after: "e2e4 e7e5"))))
    }

    @Test("A real-time move is given to the lock before it is sent")
    func sendingMoveIsHeld() async throws {
        let r = rig()
        await primeLock(r.lock)
        let gate = Gate()
        r.wire.onMove { _ in await gate.wait() }
        r.wire.feed(Lines.full())
        await r.seen.next()
        let task = Task { try await r.game.place(mv("e2e4")) }
        await r.seen.next { $0.sendState == .sending }
        #expect(isRefused(await probe(r.lock, position(after: "e2e4")), .gameInProgress))
        await gate.release()
        try await task.value
        r.wire.feed(Lines.state("e2e4"))
        await r.seen.next { $0.sendState == .sent }
        #expect(isRefused(await probe(r.lock, position(after: "e2e4")), .gameInProgress))
        await r.game.close()
    }

    @Test("A finished game is no longer held by the lock")
    func finishedClears() async throws {
        let r = rig()
        await primeLock(r.lock)
        r.wire.feed(Lines.full("e2e4 e7e5"))
        await r.seen.next()
        #expect(isRefused(await probe(r.lock, position(after: "e2e4 e7e5")), .gameInProgress))
        r.wire.feed(Lines.state("e2e4 e7e5", status: "resign", winner: "white"))
        await r.seen.next { $0.result != nil }
        #expect(isGranted(await probe(r.lock, position(after: "e2e4 e7e5"))))
        await r.game.close()
    }
}
