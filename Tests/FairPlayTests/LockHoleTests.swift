import FairPlay
import Rules
import Testing

@Suite("Fair play lock holes")
struct LockHoleTests {
    let t0 = ContinuousClock.now

    private func lock(_ policy: LockPolicy, _ knowledge: Knowledge) async -> FairPlayLock {
        let lock = FairPlayLock(policy: policy)
        await lock.update(knowledge, at: t0)
        return lock
    }

    private let any = record(["d4", "d5"])

    @Test("A placed move leaves the listed position standing under the position policy")
    func placedMoveKeepsListedPositionPosition() async {
        let listed = play(["e4", "e5"])
        let placed = play(["Nf3"], from: listed)
        let lock = await lock(.position, known([game("a", at: listed)]))
        await lock.setBoardPosition(gameID: "a", position: placed)
        #expect(refusal(await lock.viewingPermit(for: setUp(listed), at: t0)) == .standingPosition)
        #expect(refusal(await lock.evaluationPermit(for: listed, in: setUp(listed), at: t0)) == .standingPosition)
        #expect(refusal(await lock.viewingPermit(for: setUp(placed), at: t0)) == .standingPosition)
    }

    @Test("A placed move leaves the listed position closed to the engine under the lichess line")
    func placedMoveKeepsListedPositionLichess() async {
        let listed = play(["e4", "e5"])
        let placed = play(["Nf3"], from: listed)
        let lock = await lock(.lichess, known([game("a", at: listed)]))
        await lock.setBoardPosition(gameID: "a", position: placed)
        #expect(refusal(await lock.evaluationPermit(for: listed, in: setUp(listed), at: t0)) == .gameInProgress)
        #expect(refusal(await lock.evaluationPermit(for: placed, in: setUp(placed), at: t0)) == .gameInProgress)
        #expect(granted(await lock.evaluationPermit(for: .start, in: any, at: t0)))
    }

    @Test("A board position for a game the list lacks ends held permits and refuses new ones", arguments: allPolicies)
    func unlistedBoardGame(policy: LockPolicy) async throws {
        let lock = await lock(policy, known([]))
        var changes = await lock.changes().makeAsyncIterator()
        let view = try #require(try? await lock.viewingPermit(for: any, at: t0).get())
        let eval = try #require(try? await lock.evaluationPermit(for: .start, in: any, at: t0).get())
        await lock.setBoardPosition(gameID: "new", position: play(["c4"]))
        #expect(!view.isValid && !eval.isValid)
        #expect(await changes.next() == .standingSetChanged)
        #expect(refusal(await lock.viewingPermit(for: any, at: t0)) == .realTimeInProgress)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: any, at: t0)) == .realTimeInProgress)
        await lock.clearBoardPosition(gameID: "new")
        #expect(granted(await lock.viewingPermit(for: any, at: t0)))
    }

    @Test("A permit's wait ends by a change of the standing set and by its age limit, and a cancelled wait ends too", arguments: allPolicies)
    func untilEnded(policy: LockPolicy) async throws {
        let time = HandClock()
        let lock = time.lock(policy: policy)
        await lock.update(known([]), at: time.now)
        let byChange = try #require(try? await lock.viewingPermit(for: any, at: time.now).get())
        let waiting = Task { await byChange.untilEnded() }
        await lock.setBoardPosition(gameID: "x", position: .start)
        await waiting.value
        #expect(!byChange.isValid)

        await lock.clearBoardPosition(gameID: "x")
        let cancelled = try #require(try? await lock.viewingPermit(for: any, at: time.now).get())
        let held = Task { await cancelled.untilEnded() }
        held.cancel()
        await held.value
        #expect(cancelled.isValid)

        let byAge = try #require(try? await lock.evaluationPermit(for: .start, in: any, at: time.now).get())
        #expect(byAge.timeToDeadline != nil)
        time.advance(by: .seconds(301))
        await byAge.untilEnded()
        #expect(!byAge.isValid)
    }

    @Test("A permit expires when the list that justified it passes five minutes", arguments: allPolicies)
    func permitExpires(policy: LockPolicy) async throws {
        let time = HandClock()
        let lock = time.lock(policy: policy)
        await lock.update(known([]), at: time.now)
        let view = try #require(try? await lock.viewingPermit(for: any, at: time.now).get())
        let eval = try #require(try? await lock.evaluationPermit(for: .start, in: any, at: time.now).get())
        #expect(view.deadline == time.now.advanced(by: .seconds(300)))
        time.advance(by: .milliseconds(299_500))
        #expect(view.isValid && eval.isValid)
        #expect(view.timeToDeadline == .milliseconds(500))
        time.advance(by: .milliseconds(500))
        #expect(!view.isValid && !eval.isValid)
        #expect(view.timeToDeadline == .zero)
    }

    @Test("A signed-out viewing permit does not expire", arguments: allPolicies)
    func signedOutPermitHolds(policy: LockPolicy) async throws {
        let lock = FairPlayLock(policy: policy)
        await lock.update(.signedOut, at: .now - .seconds(4000))
        let view = try #require(try? await lock.viewingPermit(for: any, at: .now).get())
        #expect(view.isValid)
    }

    @Test("A list is fresh at exactly 300 seconds and stale a nanosecond later", arguments: allPolicies)
    func staleBoundary(policy: LockPolicy) async {
        let lock = await lock(policy, known([]))
        #expect(granted(await lock.viewingPermit(for: any, at: t0 + .seconds(300))))
        #expect(refusal(await lock.viewingPermit(for: any, at: t0 + .seconds(300) + .nanoseconds(1))) == .stale)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: any, at: t0 + .seconds(300) + .nanoseconds(1))) == .stale)
    }

    @Test("A list learned in the future is stale", arguments: allPolicies)
    func futureList(policy: LockPolicy) async {
        let lock = await lock(policy, known([]))
        #expect(refusal(await lock.viewingPermit(for: any, at: t0 - .seconds(5))) == .stale)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: any, at: t0 - .seconds(5))) == .stale)
    }

    @Test("An older list arriving after a newer one is ignored", arguments: allPolicies)
    func olderUpdateIgnored(policy: LockPolicy) async {
        let lock = FairPlayLock(policy: policy)
        await lock.update(known([game("a", at: play(["e4"]))]), at: t0 + .seconds(10))
        await lock.update(known([]), at: t0)
        let one = setUp(play(["e4"]))
        #expect(!granted(await lock.evaluationPermit(for: one.positions[0], in: one, at: t0 + .seconds(10))))
        await lock.update(known([]), at: t0 + .seconds(20))
        #expect(granted(await lock.evaluationPermit(for: one.positions[0], in: one, at: t0 + .seconds(20))))
    }

    @Test("Signing out clears the board and a later list knows no stale game", arguments: allPolicies)
    func signOutClearsBoard(policy: LockPolicy) async {
        let lock = await lock(policy, known([game("a", at: play(["e4"]))]))
        await lock.setBoardPosition(gameID: "a", position: play(["e4", "e5"]))
        await lock.update(.signedOut, at: t0 + .seconds(1))
        await lock.update(known([]), at: t0 + .seconds(2))
        #expect(granted(await lock.viewingPermit(for: any, at: t0 + .seconds(2))))
    }

    @Test("A game ending ends held permits", arguments: [LockPolicy.position, .lichess])
    func gameEndingEndsPermits(policy: LockPolicy) async throws {
        let far = setUp(play(["Nf3", "Nf6", "Nc3", "Nc6", "d4", "d5", "Bf4", "Bf5"]))
        let lock = await lock(policy, known([game("a", at: play(["e4"]))]))
        let view = try #require(try? await lock.viewingPermit(for: far, at: t0).get())
        let eval = try #require(try? await lock.evaluationPermit(for: far.positions[0], in: far, at: t0).get())
        #expect(view.isValid && eval.isValid)
        await lock.update(known([]), at: t0 + .seconds(5))
        #expect(!view.isValid && !eval.isValid)
        #expect(granted(await lock.viewingPermit(for: far, at: t0 + .seconds(5))))
    }

    @Test("Signing out after a permit ends it, and signing in with a game ends a signed-out viewing permit", arguments: allPolicies)
    func signOutAndIn(policy: LockPolicy) async throws {
        let lock = await lock(policy, known([]))
        let view = try #require(try? await lock.viewingPermit(for: any, at: t0).get())
        let eval = try #require(try? await lock.evaluationPermit(for: .start, in: any, at: t0).get())
        await lock.update(.signedOut, at: t0 + .seconds(1))
        #expect(!view.isValid && !eval.isValid)
        let signedOut = try #require(try? await lock.viewingPermit(for: any, at: t0 + .seconds(1)).get())
        #expect(signedOut.isValid)
        await lock.update(known([game("a", at: play(["c4"]))]), at: t0 + .seconds(2))
        #expect(!signedOut.isValid)
    }

    @Test("An en passant square counts only when a capture there is legal")
    func enPassantKey() async {
        let quiet = Position(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")!
        let quietNone = Position(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")!
        #expect(quiet.key == quietNone.key)
        let live = Position(fen: "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")!
        let liveNone = Position(fen: "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")!
        #expect(live.key != liveNone.key)
        let first = await lock(.position, known([game("a", at: quiet)]))
        #expect(!granted(await first.viewingPermit(for: setUp(quietNone), at: t0)))
        let second = await lock(.position, known([game("a", at: live)]))
        #expect(!granted(await second.viewingPermit(for: setUp(live), at: t0)))
        #expect(granted(await second.viewingPermit(for: setUp(liveNone), at: t0)))
    }

    @Test("A colour-reversed mirror of the current position is not matched")
    func mirrorNotMatched() async {
        let current = play(["e4"])
        let mirror = Position(fen: "rnbqkbnr/pppp1ppp/8/4p3/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")!
        #expect(mirror.key != current.key)
        let lock = await lock(.position, known([game("a", at: current)]))
        #expect(refusal(await lock.viewingPermit(for: setUp(current), at: t0)) == .standingPosition)
        #expect(granted(await lock.viewingPermit(for: setUp(mirror), at: t0)))
    }

    @Test("Only the game near the candidate refuses, and 49 games are granted below the limit")
    func manyGames() async {
        var random = SeededRandom(state: 5)
        var games = (0..<48).map { game("g\($0)", at: randomPosition(&random, plies: 30 + $0 % 5)) }
        let near = play(["e4", "e5", "Nf3", "Nc6"])
        games.append(game("near", at: near))
        #expect(games.count == 49)
        let lock = await lock(.position, known(games))
        let ahead = setUp(play(["Bb5"], from: near))
        #expect(refusal(await lock.viewingPermit(for: ahead, at: t0)) == .standingPosition)
        let far = setUp(play(["d4", "d5", "c4", "c6", "Nc3", "Nf6", "Nf3", "e6"]))
        #expect(granted(await lock.viewingPermit(for: far, at: t0)))
        await lock.update(known(Array(games.dropLast())), at: t0 + .seconds(1))
        #expect(granted(await lock.viewingPermit(for: ahead, at: t0 + .seconds(1))))
    }

    @Test("The two ply reach equals every position one or two legal moves away, and nothing else")
    func reachMatchesBruteForce() async {
        var random = SeededRandom(state: 21)
        let specials = [
            "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1",
            "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
            "rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3",
            "8/P6k/8/8/8/8/p6K/8 w - - 0 1",
            "r3k2r/1P4P1/8/8/8/8/1p4p1/R3K2R b KQkq - 0 1",
        ].map { Position(fen: $0)! }
        var currents = specials
        for _ in 0..<5 { currents.append(randomPosition(&random, plies: Int.random(in: 4...40, using: &random))) }
        for current in currents {
            var within = Set([current.key])
            var candidates: [Position] = [current]
            for first in current.legalMoves() {
                guard let one = current.applying(first) else { continue }
                within.insert(one.key)
                candidates.append(one)
                for second in one.legalMoves() {
                    guard let two = one.applying(second) else { continue }
                    within.insert(two.key)
                    candidates.append(two)
                }
            }
            var outside: [Position] = []
            for position in candidates.shuffled(using: &random).prefix(40) {
                for move in position.legalMoves().prefix(4) {
                    if let next = position.applying(move) { outside.append(next) }
                }
            }
            outside.append(contentsOf: (0..<10).map { _ in randomPosition(&random, plies: 20) })
            let lock = await lock(.position, known([game("a", at: current)]))
            for candidate in candidates.shuffled(using: &random).prefix(60) + outside {
                let expected = within.contains(candidate.key)
                let result = await lock.viewingPermit(for: setUp(candidate), at: t0)
                #expect(granted(result) == !expected, "\(candidate.fen) from \(current.fen)")
            }
        }
    }

    @Test("A dropped stream is removed and a released lock finishes the streams that remain")
    func streamCleanup() async throws {
        let lock = FairPlayLock()
        do {
            let stream = await lock.changes()
            #expect(await lock.listenerCount == 1)
            _ = stream
        }
        #expect(await patiently { await lock.listenerCount == 0 })

        var iterator: AsyncStream<LockChange>.Iterator
        do {
            let released = FairPlayLock()
            iterator = await released.changes().makeAsyncIterator()
        }
        #expect(await iterator.next() == nil)
    }
}
