import FairPlay
import Foundation
@testable import Game
import Lichess
import Rules
import Testing

private func isRefusedState(_ snapshot: GameSnapshot) -> Bool {
    if case .refused = snapshot.sendState { true } else { false }
}

@Suite("Moves in flight")
struct InFlightTests {
    @Test("A move placed while close runs never reaches the wire, even when close lands inside the lock call")
    func closeDuringTransmit() async throws {
        let r = rig()
        r.wire.feed(Lines.full())
        await r.seen.next()
        let hold = LockHold()
        await hold.install(on: r.game)
        let task = Task { try await r.game.place(mv("e2e4")) }
        #expect(await settle(hold.reached.value == 1))
        await r.game.close()
        await hold.release()
        try await task.value
        #expect(r.wire.calls.isEmpty)
    }

    @Test("Nothing is found on the wire after close returns, over many runs")
    func closeRace() async throws {
        for _ in 0..<60 {
            let r = rig()
            r.wire.feed(Lines.full())
            await r.seen.next()
            let task = Task { try? await r.game.place(mv("e2e4")) }
            await r.game.close()
            let atClose = r.wire.calls
            _ = await task.value
            await letTasksRun()
            #expect(r.wire.calls == atClose)
        }
    }

    @Test("A state that changes the line while a move waits on the lock sends nothing and says so")
    func lineChangesDuringTransmit() async throws {
        let r = rig()
        r.wire.feed(Lines.full())
        await r.seen.next()
        let hold = LockHold()
        await hold.install(on: r.game)
        let task = Task { try await r.game.place(mv("e2e4")) }
        #expect(await settle(hold.reached.value == 1))
        r.wire.feed(Lines.state("d2d4"))
        #expect(await settle(hold.reached.value == 2))
        await hold.release()
        try await task.value
        let truth = await r.seen.next { $0.moves == [mv("d2d4")] }
        #expect(truth.notice == "The game changed, so your move was not sent.")
        #expect(truth.sendState == .none)
        #expect(r.wire.calls.isEmpty)
        await r.game.close()
    }

    @Test("A result that arrives while a move waits on the lock sends nothing")
    func resultDuringTransmit() async throws {
        let r = rig()
        r.wire.feed(Lines.full())
        await r.seen.next()
        let hold = LockHold()
        await hold.install(on: r.game)
        let task = Task { try await r.game.place(mv("e2e4")) }
        #expect(await settle(hold.reached.value == 1))
        r.wire.feed(Lines.state("", status: "aborted"))
        #expect(await settle(hold.reached.value == 2))
        await hold.release()
        try await task.value
        let over = await r.seen.next { $0.result != nil }
        #expect(over.placedMove == nil)
        #expect(r.wire.calls.isEmpty)
        await r.game.close()
    }

    @Test("close while a move is being sent: nothing refused or sent follows, and a second close is harmless")
    func closeWhileSending() async throws {
        let r = rig()
        let gate = Gate()
        r.wire.onMove { _ in
            await gate.wait()
            throw LichessError.http(status: 400, message: "Not your turn.")
        }
        r.wire.feed(Lines.full())
        await r.seen.next()
        let task = Task { try await r.game.place(mv("e2e4")) }
        await r.seen.next { $0.sendState == .sending }
        await r.game.close()
        await r.game.close()
        #expect(await r.seen.waitForEnd())
        let count = r.seen.all.count
        await gate.release()
        try await task.value
        await letTasksRun()
        #expect(r.seen.all.count == count)
        #expect(!r.seen.all.contains(where: isRefusedState))
        await #expect(throws: GameError.notAvailable) { try await r.game.send() }
    }

    @Test("A server error is no answer: the stream decides, and a refusal below 500 still shows")
    func serverErrorIsUnanswered() async throws {
        let r = rig()
        r.wire.onMove { _ in throw LichessError.http(status: 502, message: "Bad gateway") }
        r.wire.feed(Lines.full())
        await r.seen.next()
        try await r.game.place(mv("e2e4"))
        #expect(await settle(r.wire.opens == 2))
        #expect(!r.seen.all.contains(where: isRefusedState))
        r.wire.feed(Lines.full("e2e4"), on: 1)
        let sent = await r.seen.next { $0.moves == [mv("e2e4")] && $0.sendState == .sent }
        #expect(sent.sendState == .sent)
        await r.game.close()

        let refused = rig()
        refused.wire.onMove { _ in throw LichessError.http(status: 400, message: "Not your turn.") }
        refused.wire.feed(Lines.full())
        await refused.seen.next()
        try await refused.game.place(mv("e2e4"))
        let snap = await refused.seen.next(where: isRefusedState)
        #expect(snap.sendState == .refused(reason: "Not your turn."))
        #expect(refused.wire.opens == 1)
        await refused.game.close()
    }
}

@Suite("Premoves held")
struct HeldPremoveTests {
    @Test("A premove is dropped when a takeback rolls the line back to the player's own turn")
    func rolledBack() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4"))
        await r.seen.next()
        await r.game.premove(mv("d2d4"))
        await r.seen.next { $0.premove == mv("d2d4") }
        r.wire.feed(Lines.state(""))
        let back = await r.seen.next { $0.moves.isEmpty }
        #expect(back.premove == nil)
        #expect(back.sendState == .none)
        #expect(r.wire.calls.isEmpty)
        await r.game.close()
    }

    @Test("A premove set before the first state is not held, and does not fire when the state loads")
    func beforeFirstState() async throws {
        let r = rig()
        await r.game.premove(mv("d2d4"))
        r.wire.feed(Lines.full("e2e4 e7e5"))
        let first = await r.seen.next()
        #expect(first.premove == nil)
        #expect(first.sendState == .none)
        #expect(r.wire.calls.isEmpty)
        await r.game.close()
    }

    @Test("A premove still answers the opponent's reply on a line that grew")
    func extended() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4"))
        await r.seen.next()
        await r.game.premove(mv("d2d4"))
        r.wire.feed(Lines.state("e2e4 e7e5"))
        let played = await r.seen.next { $0.sendState == .sending }
        #expect(played.moves.last == mv("d2d4"))
        await r.game.close()
    }
}

@Suite("Stream ends")
struct StreamEndTests {
    @Test("A stream that finishes cleanly with the game still on ends the source with a reason")
    func cleanFinish() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4"))
        await r.seen.next()
        r.wire.finish()
        #expect(await r.seen.waitForEnd())
        #expect(await r.game.unplayableReason == "The connection to this game was lost.")
        let last = try #require(r.seen.last)
        #expect(last.notice == "The connection to this game was lost.")
        await #expect(throws: GameError.notAvailable) { try await r.game.resign() }
        await r.game.close()
    }

    @Test("A stream that finishes before the game arrives also ends with a reason")
    func cleanFinishBeforeGame() async throws {
        let r = rig()
        r.wire.finish()
        #expect(await r.seen.waitForEnd())
        #expect(await r.game.unplayableReason == "The connection to this game was lost.")
        await r.game.close()
    }

    @Test("A stream that finishes after the result is not a lost connection")
    func finishAfterResult() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 e7e5", status: "resign", winner: "white"))
        await r.seen.next()
        r.wire.finish()
        await letTasksRun()
        #expect(await r.game.unplayableReason == nil)
        #expect(!r.seen.finished)
        await r.game.close()
    }

    @Test("Each kind of error says its own reason", arguments: [
        (LichessError.http(status: 401, message: nil), "You are signed out. Sign in again."),
        (LichessError.unauthorized, "You are signed out. Sign in again."),
        (LichessError.transport("offline"), "The connection to this game was lost."),
        (LichessError.decoding("bad"), "Bedford could not read what Lichess sent."),
        (LichessError.http(status: 500, message: nil), "Bedford cannot play this game. Open it on lichess.org."),
    ])
    func reasons(error: LichessError, words: String) async throws {
        let r = rig()
        r.wire.finish(throwing: error)
        #expect(await r.seen.waitForEnd())
        #expect(await r.game.unplayableReason == words)
        await r.game.close()
    }

    @Test("A consumer that stops listening ends the game and frees the lock")
    func droppedConsumer() async throws {
        let r = rig()
        await primeLock(r.lock)
        r.wire.feed(Lines.full("e2e4 e7e5"))
        await r.seen.next()
        #expect(isRefused(await probe(r.lock, position(after: "e2e4 e7e5")), .gameInProgress))
        r.seen.cancel()
        let freed = await patiently { isGranted(await probe(r.lock, position(after: "e2e4 e7e5"))) }
        #expect(freed)
        await #expect(throws: GameError.notAvailable) { try await r.game.resign() }
    }
}

@Suite("After the result and offers")
struct ResultAndOfferTests {
    @Test("Every call on a finished live game is turned away")
    func gameOver() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 e7e5", status: "resign", winner: "white"))
        await r.seen.next()
        await #expect(throws: GameError.gameOver) { try await r.game.place(mv("g1f3")) }
        await #expect(throws: GameError.gameOver) { try await r.game.send() }
        await #expect(throws: GameError.gameOver) { try await r.game.askTakeback() }
        await #expect(throws: GameError.gameOver) { try await r.game.offerDraw() }
        await #expect(throws: GameError.gameOver) { try await r.game.answerOffer(.draw, accept: true) }
        await #expect(throws: GameError.gameOver) { try await r.game.resign() }
        await #expect(throws: GameError.gameOver) { try await r.game.abort() }
        #expect(r.wire.calls.isEmpty)
        await r.game.close()
    }

    @Test("An offer that is not pending cannot be answered, and a pending one can")
    func staleOffer() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 e7e5"))
        await r.seen.next()
        await #expect(throws: GameError.nothingPlaced) { try await r.game.answerOffer(.draw, accept: true) }
        await #expect(throws: GameError.nothingPlaced) { try await r.game.answerOffer(.takeback, accept: true) }
        #expect(r.wire.calls.isEmpty)

        r.wire.feed(Lines.state("e2e4 e7e5", bdraw: true))
        await r.seen.next { $0.offers.drawOfferedBy == .black }
        await #expect(throws: GameError.nothingPlaced) { try await r.game.answerOffer(.takeback, accept: true) }
        try await r.game.answerOffer(.draw, accept: false)

        r.wire.feed(Lines.state("e2e4 e7e5", btakeback: true))
        await r.seen.next { $0.offers.takebackProposedBy == .black }
        await #expect(throws: GameError.nothingPlaced) { try await r.game.answerOffer(.draw, accept: true) }
        try await r.game.answerOffer(.takeback, accept: true)
        #expect(r.wire.calls == ["draw no", "takeback yes"])

        r.wire.feed(Lines.state("e2e4 e7e5"))
        await r.seen.next { $0.offers == PendingOffers() }
        await #expect(throws: GameError.nothingPlaced) { try await r.game.answerOffer(.takeback, accept: true) }
        await r.game.close()
    }
}

@Suite("Clock edges")
struct ClockEdgeTests {
    @Test("In correspondence the player's clock keeps running while a move is placed and sent, and the opponent's starts once the server has it")
    func correspondencePlaced() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4 e7e5", realTime: false))
        let first = await r.seen.next()
        #expect(first.clockRunsFor == .white)

        try await r.game.place(mv("g1f3"))
        let placed = await r.seen.next { $0.sendState == .placed }
        #expect(placed.clockRunsFor == .white)

        try await r.game.send()
        let sending = await r.seen.next { $0.sendState == .sending }
        #expect(sending.clockRunsFor == .white)

        r.wire.feed(Lines.state("e2e4 e7e5 g1f3"))
        let sent = await r.seen.next { $0.moves.count == 3 }
        #expect(sent.sendState == .sent)
        #expect(sent.clockRunsFor == .black)
        await r.game.close()
    }

    @Test("clockRunsFor reads a placed move as not yet made")
    func clockRunsForPlaced() {
        let players: [Side: PlayerInfo] = [.white: PlayerInfo(name: "W"), .black: PlayerInfo(name: "B")]
        func snapshot(_ moves: String, kind: GameKind, state: SendState, placed: Move?) -> GameSnapshot {
            var positions = [Position.start]
            var made: [Move] = []
            for text in moves.split(separator: " ") {
                let move = UCI.normalize(String(text), in: positions.last!)!
                made.append(move)
                positions.append(positions.last!.applying(move)!)
            }
            return GameSnapshot(
                id: "x", kind: kind, positions: positions, moves: made, playerSide: .white, players: players,
                sendState: state, placedMove: placed
            )
        }
        #expect(snapshot("e2e4 e7e5", kind: .realTime, state: .none, placed: nil).clockRunsFor == .white)
        #expect(snapshot("e2e4 e7e5 g1f3", kind: .realTime, state: .placed, placed: mv("g1f3")).clockRunsFor == .white)
        #expect(snapshot("e2e4 e7e5 g1f3", kind: .realTime, state: .sent, placed: nil).clockRunsFor == .black)
        #expect(snapshot("e2e4", kind: .realTime, state: .placed, placed: mv("e2e4")).clockRunsFor == nil)
        #expect(snapshot("e2e4", kind: .correspondence, state: .placed, placed: mv("e2e4")).clockRunsFor == .white)
    }

    @Test("A reading asked about before it was learned never reads above itself")
    func negativeElapsed() async throws {
        let t0 = ContinuousClock.now
        let r = rig(now: { t0 })
        r.wire.feed(Lines.full("e2e4 e7e5"))
        let snap = await r.seen.next()
        #expect(snap.clockRunsFor == .white)
        #expect(snap.remaining(for: .white, at: t0 - .seconds(10)) == .seconds(300))
        await r.game.close()
    }

    @Test("A list read from before the first state is not trusted, and one read after it is")
    func staleListReading() async throws {
        let t0 = ContinuousClock.now
        let early = rig(now: { t0 })
        await early.game.supplySecondsLeft(86_400, readAt: t0 - .seconds(30))
        early.wire.feed(Lines.full(realTime: false, wtime: 172_800_000, btime: 259_200_000))
        let a = await early.seen.next()
        #expect(a.whiteClock == ClockReading(remaining: .seconds(172_800), learnedAt: t0))
        await early.game.close()

        let late = rig(now: { t0 })
        await late.game.supplySecondsLeft(86_400, readAt: t0)
        late.wire.feed(Lines.full(realTime: false, wtime: 172_800_000, btime: 259_200_000))
        let b = await late.seen.next()
        #expect(b.whiteClock == ClockReading(remaining: .seconds(86_400), learnedAt: t0))
        await late.game.close()
    }

    @Test("A list reading for an earlier ply is not applied once the game has moved on")
    func movedOn() async throws {
        let t0 = ContinuousClock.now
        let r = rig(now: { t0 })
        r.wire.feed(Lines.full("", realTime: false, wtime: 172_800_000, btime: 259_200_000))
        await r.seen.next()
        await r.game.supplySecondsLeft(86_400, readAt: t0 - .seconds(5))
        r.wire.feed(Lines.state("e2e4 e7e5", wtime: 100_000_000, btime: 259_200_000))
        let after = await r.seen.next { $0.moves.count == 2 }
        #expect(after.whiteClock?.remaining == .milliseconds(100_000_000))
        await r.game.close()
    }
}
