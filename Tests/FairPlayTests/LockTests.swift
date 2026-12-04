import FairPlay
import Rules
import Testing

@Suite("Fair play lock")
struct LockTests {
    let t0 = ContinuousClock.now

    private func lock(_ policy: LockPolicy, _ knowledge: Knowledge) async -> FairPlayLock {
        let lock = FairPlayLock(policy: policy)
        await lock.update(knowledge, at: t0)
        return lock
    }

    private let italian = ["e4", "e5", "Nf3", "Nc6", "Bb5"]

    @Test("A game in progress refuses an evaluation permit for its position and every earlier one", arguments: allPolicies)
    func gameInProgressRefusesEvaluation(policy: LockPolicy) async {
        let whole = record(italian)
        let lock = await lock(policy, known([game("a", at: whole.positions.last)]))
        for position in whole.positions {
            let result = await lock.evaluationPermit(for: position, in: whole, at: t0)
            #expect(!granted(result), "granted at \(position.fen)")
        }
    }

    @Test("Rule 1 holds for the record of a game in progress, whatever else the list holds", arguments: allPolicies)
    func recordOfGameInProgress(policy: LockPolicy) async {
        let whole = record(italian)
        let other = game("b", at: play(["d4", "d5"]))
        let lock = await lock(policy, known([other, game("a", at: whole.positions.last)]))
        let result = await lock.evaluationPermit(for: .start, in: whole, at: t0)
        #expect(refusal(result) != nil)
    }

    @Test("With no list, a stale list and a failed read, both permits are refused", arguments: allPolicies)
    func unknownMeansClosed(policy: LockPolicy) async {
        let any = record(["d4", "d5"])
        let fresh = FairPlayLock(policy: policy)
        #expect(refusal(await fresh.evaluationPermit(for: .start, in: any, at: t0)) == .unknown("no list read yet"))
        #expect(refusal(await fresh.viewingPermit(for: any, at: t0)) == .unknown("no list read yet"))

        let failed = await lock(policy, .unknown("offline"))
        #expect(refusal(await failed.evaluationPermit(for: .start, in: any, at: t0)) == .unknown("offline"))
        #expect(refusal(await failed.viewingPermit(for: any, at: t0)) == .unknown("offline"))

        let old = await lock(policy, known([]))
        #expect(refusal(await old.evaluationPermit(for: .start, in: any, at: t0 + .seconds(301))) == .stale)
        #expect(refusal(await old.viewingPermit(for: any, at: t0 + .seconds(301))) == .stale)
    }

    @Test("A list learned 4 minutes 59 seconds ago is fresh and 5 minutes 1 second ago is stale", arguments: allPolicies)
    func staleness(policy: LockPolicy) async {
        let any = record(["d4", "d5"])
        let lock = await lock(policy, known([]))
        #expect(granted(await lock.viewingPermit(for: any, at: t0 + .seconds(299))))
        #expect(granted(await lock.evaluationPermit(for: .start, in: any, at: t0 + .seconds(299))))
        #expect(refusal(await lock.viewingPermit(for: any, at: t0 + .seconds(301))) == .stale)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: any, at: t0 + .seconds(301))) == .stale)
        await lock.update(known([]), at: t0 + .seconds(300))
        #expect(granted(await lock.viewingPermit(for: any, at: t0 + .seconds(301))))
    }

    @Test("Signed out, the evaluation permit is refused and the viewing permit is granted", arguments: allPolicies)
    func signedOut(policy: LockPolicy) async {
        let any = record(["d4", "d5"])
        let lock = await lock(policy, .signedOut)
        #expect(granted(await lock.viewingPermit(for: any, at: t0)))
        #expect(granted(await lock.viewingPermit(for: any, at: t0 + .seconds(3600))))
        #expect(refusal(await lock.evaluationPermit(for: .start, in: any, at: t0)) != nil)
    }

    @Test("A list of fifty refuses the evaluation permit and the viewing permit", arguments: allPolicies)
    func truncatedList(policy: LockPolicy) async {
        let any = record(["d4", "d5"])
        let fifty = (0..<50).map { game("g\($0)", at: nil) }
        let flagged = await lock(policy, .known(games: [game("a", at: .start)], truncated: true))
        #expect(refusal(await flagged.evaluationPermit(for: .start, in: any, at: t0)) == .truncatedList)
        #expect(refusal(await flagged.viewingPermit(for: any, at: t0)) == .truncatedList)

        let counted = await lock(policy, known(fifty.map { game($0.id, at: .start) }))
        #expect(refusal(await counted.evaluationPermit(for: .start, in: any, at: t0)) == .truncatedList)
        #expect(refusal(await counted.viewingPermit(for: any, at: t0)) == .truncatedList)
    }

    @Test("An unreadable position refuses both permits", arguments: allPolicies)
    func unreadablePosition(policy: LockPolicy) async {
        #expect(Position(fen: "8/8/8/8/8/8/8/8 w - - 0 1") == nil)
        let any = record(["d4", "d5"])
        let lock = await lock(policy, known([game("a", at: nil)]))
        #expect(refusal(await lock.evaluationPermit(for: .start, in: any, at: t0)) == .unreadablePosition)
        #expect(refusal(await lock.viewingPermit(for: any, at: t0)) == .unreadablePosition)
    }

    @Test("A board position fills a position the list could not read")
    func boardRepairsUnreadable() async {
        let any = setUp(play(["Nf3", "Nf6", "Nc3", "Nc6", "d4", "d5"]))
        let lock = await lock(.position, known([game("a", at: nil)]))
        await lock.setBoardPosition(gameID: "a", position: play(["e4", "e5"]))
        #expect(granted(await lock.viewingPermit(for: any, at: t0)))
    }

    @Test("A placed move's position counts as standing", arguments: bothPolicies)
    func placedMoveStands(policy: LockPolicy) async {
        let listed = play(["e4", "e5"])
        let placed = play(["Nf3"], from: listed)
        // Three plies from the listed position and two from the placed one.
        let reaches = play(["Nc6", "Bb5"], from: placed)
        let library = setUp(reaches)
        let lock = await lock(policy, known([game("a", at: listed)]))
        if policy == .position { #expect(granted(await lock.viewingPermit(for: library, at: t0))) }
        await lock.setBoardPosition(gameID: "a", position: placed)
        #expect(!granted(await lock.viewingPermit(for: library, at: t0)))
        #expect(!granted(await lock.viewingPermit(for: setUp(placed), at: t0)))
        await lock.clearBoardPosition(gameID: "a")
        if policy == .position { #expect(granted(await lock.viewingPermit(for: library, at: t0))) }
    }

    @Test("A real-time game in progress refuses both permits under every policy", arguments: allPolicies)
    func realTimeClosesEverything(policy: LockPolicy) async {
        let unrelated = record(["Nf3", "Nf6", "Nc3", "Nc6", "d4", "d5"])
        let lock = await lock(policy, known([game("rt", at: play(["e4"]), realTime: true)]))
        #expect(refusal(await lock.viewingPermit(for: unrelated, at: t0)) == .realTimeInProgress)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: unrelated, at: t0)) == .realTimeInProgress)
    }

    @Test("Under A a finished game sharing the current position is refused by position, not by move order, and is granted once clear")
    func positionLockTranspositions() async {
        let current = play(["e4", "e5", "Nf3", "Nc6"])
        let byOtherOrder = record(["Nf3", "Nc6", "e4", "e5"])
        #expect(byOtherOrder.positions.last!.key == current.key)
        let lock = await lock(.position, known([game("a", at: current)]))
        #expect(refusal(await lock.viewingPermit(for: byOtherOrder, at: t0)) == .standingPosition)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: byOtherOrder, at: t0)) == .standingPosition)
        let clear = record(["d4", "d5", "c4", "e6"])
        #expect(granted(await lock.viewingPermit(for: clear, at: t0)))
        #expect(granted(await lock.evaluationPermit(for: clear.positions[2], in: clear, at: t0)))
    }

    @Test("Under A a position one ply and two plies ahead by another move order is refused and three plies ahead is granted")
    func positionLockTwoPlySet() async {
        let current = play(["Nf3", "Nf6"])
        let oneAhead = record(["Nc3", "Nf6", "Nf3"])
        let twoAhead = record(["Nc3", "Nc6", "Nf3", "Nf6"])
        let threeAhead = play(["Nc3", "Nc6", "d4"], from: current)
        #expect(oneAhead.positions.last!.key == play(["Nc3"], from: current).key)
        #expect(twoAhead.positions.last!.key == play(["Nc3", "Nc6"], from: current).key)
        let lock = await lock(.position, known([game("a", at: current)]))
        #expect(refusal(await lock.viewingPermit(for: oneAhead, at: t0)) == .standingPosition)
        #expect(refusal(await lock.viewingPermit(for: twoAhead, at: t0)) == .standingPosition)
        #expect(granted(await lock.viewingPermit(for: setUp(threeAhead), at: t0)))
    }

    @Test("Under A a position differing only in castling rights is a different key")
    func castlingRightsDiffer() async {
        let full = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")!
        let partial = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQ - 0 1")!
        #expect(full.key != partial.key)
        let lock = await lock(.position, known([game("a", at: full)]))
        #expect(!granted(await lock.viewingPermit(for: setUp(full), at: t0)))
        #expect(granted(await lock.viewingPermit(for: setUp(partial), at: t0)))
    }

    @Test("Under A a permit issued before a game started is invalid once it starts, and the standing set announces the change")
    func positionLockCacheBehindPermit() async {
        let lock = await lock(.position, known([]))
        let stream = await lock.changes()
        var iterator = stream.makeAsyncIterator()
        let finished = record(["e4", "e5", "Nf3"])
        guard case .success(let permit) = await lock.evaluationPermit(for: .start, in: finished, at: t0) else {
            Issue.record("expected a permit")
            return
        }
        #expect(permit.isValid)
        await lock.update(known([game("a", at: play(["e4", "e5"]))]), at: t0 + .seconds(10))
        #expect(!permit.isValid)
        #expect(await iterator.next() == .standingSetChanged)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: finished, at: t0 + .seconds(10))) == .standingPosition)
    }

    @Test("A permit issued, then a game starting, makes isValid false for both kinds", arguments: allPolicies)
    func gameStartInvalidates(policy: LockPolicy) async {
        let lock = await lock(policy, known([]))
        let any = record(["d4", "d5"])
        guard case .success(let view) = await lock.viewingPermit(for: any, at: t0),
              case .success(let eval) = await lock.evaluationPermit(for: .start, in: any, at: t0)
        else {
            Issue.record("expected permits")
            return
        }
        #expect(view.isValid && eval.isValid)
        await lock.update(known([game("a", at: play(["c4"]))]), at: t0)
        #expect(!view.isValid && !eval.isValid)
    }

    @Test("A move in a game, a placed move and a game ending each end permits; a change of time alone does not", arguments: allPolicies)
    func permitLifetime(policy: LockPolicy) async throws {
        let any = record(["d4", "d5"])
        let one = play(["e4"])
        let lock = await lock(policy, known([game("a", at: one)]))
        let clear = setUp(play(["Nf3", "Nf6", "Nc3", "Nc6", "d4", "d5", "Bf4", "Bf5"]))
        // Under absolute nothing is grantable while a game stands, so check validity against a signed-out viewer.
        let signedOut = FairPlayLock(policy: policy)
        await signedOut.update(.signedOut, at: t0)
        guard case .success(let permit) = await signedOut.viewingPermit(for: any, at: t0) else {
            Issue.record("expected a permit")
            return
        }
        await signedOut.update(.signedOut, at: t0 + .seconds(500))
        #expect(permit.isValid)

        if policy == .absolute {
            #expect(refusal(await lock.viewingPermit(for: clear, at: t0)) == .gameInProgress)
            await lock.update(known([]), at: t0 + .seconds(60))
            #expect(granted(await lock.viewingPermit(for: clear, at: t0 + .seconds(60))))
            return
        }
        let held = try #require(try? await lock.viewingPermit(for: clear, at: t0).get())
        let evaluation = try #require(try? await lock.evaluationPermit(for: clear.positions[0], in: clear, at: t0).get())
        await lock.update(known([game("a", at: one)]), at: t0 + .seconds(60))
        #expect(held.isValid && evaluation.isValid)
        await lock.setBoardPosition(gameID: "a", position: play(["e4", "e5"]))
        #expect(!held.isValid && !evaluation.isValid)

        let second = try #require(try? await lock.viewingPermit(for: clear, at: t0 + .seconds(60)).get())
        await lock.update(known([]), at: t0 + .seconds(61))
        #expect(!second.isValid)
    }

    @Test("Every caller of changes receives a standing set change")
    func changesReachEveryCaller() async {
        let lock = await lock(.absolute, known([]))
        var first = await lock.changes().makeAsyncIterator()
        var second = await lock.changes().makeAsyncIterator()
        await lock.update(known([game("a", at: .start)]), at: t0)
        #expect(await first.next() == .standingSetChanged)
        #expect(await second.next() == .standingSetChanged)
        await lock.setBoardPosition(gameID: "a", position: play(["e4"]))
        #expect(await first.next() == .standingSetChanged)
        #expect(await second.next() == .standingSetChanged)
    }

    @Test("Under A a game in progress at the starting position refuses both permits")
    func positionLockOpeningCase() async {
        let lock = await lock(.position, known([game("a", at: .start)]))
        let finished = record(["d4", "d5", "c4"])
        #expect(refusal(await lock.evaluationPermit(for: .start, in: finished, at: t0)) == .standingPosition)
        #expect(refusal(await lock.viewingPermit(for: finished, at: t0)) == .standingPosition)
    }

    @Test("Under B any game in progress refuses both permits")
    func absoluteLock() async {
        let far = record(["Nf3", "Nf6", "Nc3", "Nc6", "d4", "d5", "Bf4", "Bf5"])
        let lock = await lock(.absolute, known([game("a", at: play(["e4", "e5"]))]))
        #expect(refusal(await lock.evaluationPermit(for: far.positions[4], in: far, at: t0)) == .gameInProgress)
        #expect(refusal(await lock.viewingPermit(for: far, at: t0)) == .gameInProgress)
    }

    @Test("Under C the engine is closed on a game in progress and Review and Watch stay open")
    func lichessLine() async {
        let current = play(["e4", "e5"])
        let lock = await lock(.lichess, known([game("a", at: current)]))
        let other = record(["d4", "d5"])
        #expect(granted(await lock.viewingPermit(for: other, at: t0)))
        #expect(granted(await lock.evaluationPermit(for: .start, in: other, at: t0)))
        let same = record(["e4", "e5"])
        #expect(granted(await lock.viewingPermit(for: same, at: t0)))
        #expect(refusal(await lock.evaluationPermit(for: .start, in: same, at: t0)) == .gameInProgress)
    }

    @Test("Under the absolute policy with any game in progress no permit is ever granted")
    func absoluteNeverGrantsProperty() async {
        var random = SeededRandom(state: 7)
        for round in 0..<300 {
            let current = randomPosition(&random, plies: Int.random(in: 0...60, using: &random))
            let other = randomPosition(&random, plies: Int.random(in: 0...60, using: &random))
            let listed = [game("a", at: current, realTime: round % 7 == 0)]
            let lock = await lock(.absolute, known(listed))
            let records = [setUp(other), setUp(current), record([], from: .start)]
            for each in records {
                for position in each.positions {
                    #expect(!granted(await lock.evaluationPermit(for: position, in: each, at: t0)))
                }
                #expect(!granted(await lock.viewingPermit(for: each, at: t0)))
            }
        }
    }

    @Test("Under the position policy a record holding the current position is never granted over random positions")
    func positionNeverGrantsCurrentProperty() async {
        var random = SeededRandom(state: 11)
        for _ in 0..<150 {
            let current = randomPosition(&random, plies: Int.random(in: 0...50, using: &random))
            let lock = await lock(.position, known([game("a", at: current)]))
            let holder = setUp(current)
            #expect(!granted(await lock.evaluationPermit(for: current, in: holder, at: t0)))
            #expect(!granted(await lock.viewingPermit(for: holder, at: t0)))
            for move in current.legalMoves().prefix(3) {
                let ahead = setUp(current.applying(move)!)
                #expect(!granted(await lock.viewingPermit(for: ahead, at: t0)))
            }
        }
    }

    @Test("The standing set for fifty games is computed in well under 100 ms")
    func standingSetTiming() async {
        var random = SeededRandom(state: 99)
        let games = (0..<50).map { game("g\($0)", at: randomPosition(&random, plies: 24 + $0 % 8)) }
        let lock = FairPlayLock(policy: .position)
        let clock = ContinuousClock()
        #if DEBUG
        let budget = Duration.seconds(2)
        #else
        let budget = Duration.milliseconds(100)
        #endif
        let elapsed = await clock.measure {
            await lock.update(.known(games: games, truncated: true), at: t0)
        }
        print("standing set for fifty games: \(elapsed)")
        if QuietRun.isOn { #expect(elapsed < budget) }

        let long = record(["Nf3", "Nf6", "Nc3", "Nc6", "d4", "d5", "Bf4", "Bf5", "e3", "e6", "Bd3", "Bd6"])
        await lock.update(known(Array(games.prefix(49))), at: t0)
        var result: Result<ViewingPermit, Refusal>?
        let asked = await clock.measure {
            result = await lock.viewingPermit(for: long, at: t0)
        }
        #expect(result.map(granted) == true)
        print("one permit request against fifty games: \(asked)")
        if QuietRun.isOn { #expect(asked < budget) }
    }
}
