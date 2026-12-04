import FairPlay
import Foundation
import Game
import Rules
import Testing

private func emptyLock() async -> FairPlayLock {
    let lock = FairPlayLock(policy: .absolute)
    await lock.update(.known(games: [], truncated: false), at: .now)
    return lock
}

private func practicePermit(_ lock: FairPlayLock) async throws -> PracticePermit {
    try (await lock.practicePermit(at: .now)).get()
}

private func startAGame(_ lock: FairPlayLock) async {
    await lock.update(
        .known(games: [GameInProgress(id: "new", position: .start, isRealTime: false)], truncated: false), at: .now
    )
}

/// A machine that notes when it was asked and ended, and can hold its reply until the test lets it go. It answers
/// even after its permit has ended, which a correct game must not play.
private final class WatchedOpponent: PracticeOpponent, @unchecked Sendable {
    let permit: PracticePermit
    let name = "Machine, level 3"
    private let holds: Bool
    private let lock = NSLock()
    private var ended: ContinuousClock.Instant?
    private var count = 0
    private var held: [CheckedContinuation<Void, Never>] = []

    init(permit: PracticePermit, holds: Bool = false) {
        self.permit = permit
        self.holds = holds
    }

    var endedAt: ContinuousClock.Instant? { lock.withLock { ended } }
    var asked: Int { lock.withLock { count } }

    func reply(start: Position, moves: [Move]) async -> Move? {
        lock.withLock { count += 1 }
        if holds {
            await withCheckedContinuation { continuation in lock.withLock { held.append(continuation) } }
        }
        let position = moves.reduce(start) { $0.applying($1) ?? $0 }
        return position.legalMoves().min { $0.uci < $1.uci }
    }

    func release() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { held = [] }
            return held
        }
        for continuation in waiting { continuation.resume() }
    }

    func end() async {
        lock.withLock { if ended == nil { ended = .now } }
    }
}

@Suite("Practice game")
struct PracticeGameTests {
    @Test("An opponent and its game can only be built with a practice permit. A call without one does not compile")
    func needsAPermit() async throws {
        let build: (PracticePermit, String, [String]) -> InstantOpponent = InstantOpponent.init(permit:name:recorded:)
        let held: (any PracticeOpponent) -> PracticePermit = { $0.permit }
        let open: (any PracticeOpponent, Position, Side, String, @escaping @Sendable (PracticeEnd) async -> PracticeNext)
            -> PracticeGame = PracticeGame.init(opponent:start:playerSide:playerName:next:)
        _ = (build, held, open)
        let lock = await emptyLock()
        await startAGame(lock)
        await #expect(throws: Refusal.gameInProgress) { try await lock.practicePermit(at: .now).get() }
    }

    @Test("The machine answers a move at once with a legal move, and is named beside the board")
    func answers() async throws {
        let lock = await emptyLock()
        let machine = InstantOpponent(permit: try await practicePermit(lock), name: "Machine, level 3", recorded: ["e5"])
        let game = PracticeGame(opponent: machine, playerSide: .white)
        let seen = Collector(game.snapshots)
        let first = await seen.next()
        #expect(first.kind == .realTime)
        #expect(first.playerSide == .white)
        #expect(first.players[.black]?.name == "Machine, level 3")
        #expect(first.players[.white]?.name == "You")
        try await game.place(mv("e2e4"))
        let answered = await seen.next { $0.moves.count == 2 && $0.placedMove == nil }
        #expect(answered.moves.map(\.uci) == ["e2e4", "e7e5"])
        #expect(answered.sendState == .none)
        #expect(seen.all.allSatisfy { $0.notice == nil }, "nothing but moves is shown")
        try await game.place(mv("g1f3"))
        let later = await seen.next { $0.moves.count == 4 && $0.placedMove == nil }
        #expect(position(after: "e2e4 e7e5 g1f3").legalMoves().contains(later.moves[3]), "past its record it still plays a legal move")
        await game.close()
    }

    @Test("As Black the player waits and the machine moves first")
    func machineFirst() async throws {
        let lock = await emptyLock()
        let game = PracticeGame(opponent: InstantOpponent(permit: try await practicePermit(lock), name: "Machine"), playerSide: .black)
        let seen = Collector(game.snapshots)
        let moved = await seen.next { $0.moves.count == 1 && $0.placedMove == nil }
        #expect(Position.start.legalMoves().contains(moved.moves[0]))
        #expect(moved.current.sideToMove == .black)
        await game.close()
    }

    @Test("While the machine plays, the player cannot move its side")
    func ownSideOnly() async throws {
        let lock = await emptyLock()
        let machine = WatchedOpponent(permit: try await practicePermit(lock), holds: true)
        let game = PracticeGame(opponent: machine, playerSide: .white)
        let seen = Collector(game.snapshots)
        await seen.next()
        try await game.place(mv("e2e4"))
        await seen.next { $0.moves.count == 1 && $0.sendState == .sent }
        await #expect(throws: GameError.notAvailable) { try await game.place(mv("e7e5")) }
        machine.release()
        await seen.next { $0.moves.count == 2 }
        await game.close()
    }

    @Test("A game that starts ends the opponent within 100 ms, and the game goes on as two players with the reason")
    func gameStartEndsTheMachine() async throws {
        let lock = await emptyLock()
        let machine = WatchedOpponent(permit: try await practicePermit(lock))
        let game = PracticeGame(opponent: machine, playerSide: .white) { end in
            .twoPlayers(end == .permitEnded ? "A game started." : "It failed.")
        }
        let seen = Collector(game.snapshots)
        try await game.place(mv("e2e4"))
        await seen.next { $0.moves.count == 2 && $0.placedMove == nil }
        #expect(await game.hasOpponent)

        let before = ContinuousClock.now
        await startAGame(lock)
        #expect(await patiently { machine.endedAt != nil })
        let ended = try #require(machine.endedAt)
        if QuietRun.isOn { #expect(ended - before < .milliseconds(100)) }

        let after = await seen.next { $0.kind == .local }
        #expect(after.notice == "A game started.")
        #expect(after.players[.black]?.name == "Black")
        #expect(after.moves.count == 2, "the game itself is kept")
        #expect(await !game.hasOpponent)

        let asked = machine.asked
        try await game.place(mv("g1f3"))
        let third = await seen.next { $0.moves.count == 3 && $0.sendState == .sent }
        #expect(third.notice == nil, "the reason holds for one snapshot")
        try await game.place(mv("b8c6"))
        let fourth = await seen.next { $0.moves.count == 4 && $0.sendState == .sent }
        #expect(fourth.kind == .local)
        #expect(machine.asked == asked, "nothing asks the machine again")
        await game.close()
    }

    @Test("A reply that lands after its permit ended is never played")
    func lateReplyIsDropped() async throws {
        let lock = await emptyLock()
        let machine = WatchedOpponent(permit: try await practicePermit(lock), holds: true)
        let game = PracticeGame(opponent: machine, playerSide: .white)
        let seen = Collector(game.snapshots)
        try await game.place(mv("e2e4"))
        await seen.next { $0.moves.count == 1 && $0.sendState == .sent }
        #expect(await patiently { machine.asked == 1 })
        await startAGame(lock)
        let after = await seen.next { $0.kind == .local }
        #expect(after.notice == PracticeGame.endedWords)
        machine.release()
        for _ in 0..<200 { await Task.yield() }
        #expect(seen.last?.moves.count == 1)
        await game.close()
    }

    @Test("A new permit brings a new opponent, and the old one is ended first")
    func renewed() async throws {
        let lock = await emptyLock()
        let old = WatchedOpponent(permit: try await practicePermit(lock))
        let game = PracticeGame(opponent: old, playerSide: .white) { _ in
            await lock.update(.known(games: [], truncated: false), at: .now)
            guard let permit = try? await lock.practicePermit(at: .now).get() else { return .twoPlayers("closed") }
            return .goOn(InstantOpponent(permit: permit, name: "Machine", recorded: ["c5"]))
        }
        let seen = Collector(game.snapshots)
        await seen.next()
        await startAGame(lock)
        #expect(await patiently { old.endedAt != nil })
        #expect(await patiently { await game.hasOpponent })
        try await game.place(mv("e2e4"))
        let answered = await seen.next { $0.moves.count == 2 && $0.placedMove == nil }
        #expect(answered.moves[1].uci == "c7c5")
        #expect(answered.kind == .realTime)
        #expect(old.asked == 0)
        await game.close()
    }

    @Test("A takeback returns the player's move and the machine's answer to it")
    func takeback() async throws {
        let lock = await emptyLock()
        let game = PracticeGame(opponent: InstantOpponent(permit: try await practicePermit(lock), name: "Machine"), playerSide: .white)
        let seen = Collector(game.snapshots)
        try await game.place(mv("e2e4"))
        await seen.next { $0.moves.count == 2 && $0.placedMove == nil }
        try await game.askTakeback()
        let back = await seen.next { $0.moves.isEmpty }
        #expect(back.current.sideToMove == .white)
        await game.close()
    }

    @Test("A draw offer is answered in words and nothing stands offered")
    func drawOffer() async throws {
        let lock = await emptyLock()
        let game = PracticeGame(opponent: InstantOpponent(permit: try await practicePermit(lock), name: "Machine"), playerSide: .white)
        let seen = Collector(game.snapshots)
        try await game.place(mv("e2e4"))
        await seen.next { $0.moves.count == 2 && $0.placedMove == nil }
        try await game.offerDraw()
        let told = await seen.next { $0.notice != nil }
        #expect(told.notice == "The machine takes no draw offers. Play on, or resign.")
        #expect(told.offers.drawOfferedBy == nil)
        await game.close()
    }

    @Test("The opponent is ended when the game is over and when it is closed")
    func endsWithTheGame() async throws {
        let lock = await emptyLock()
        let resigned = WatchedOpponent(permit: try await practicePermit(lock))
        let first = PracticeGame(opponent: resigned, playerSide: .white)
        let seen = Collector(first.snapshots)
        try await first.place(mv("e2e4"))
        await seen.next { $0.moves.count == 2 && $0.placedMove == nil }
        try await first.resign()
        let over = await seen.next { $0.result != nil }
        #expect(over.result == GameResult(outcome: .win(.black), reason: .resignation))
        #expect(await patiently { resigned.endedAt != nil })

        let closed = WatchedOpponent(permit: try await practicePermit(lock))
        let second = PracticeGame(opponent: closed, playerSide: .white)
        await second.close()
        #expect(closed.endedAt != nil)
    }
}
