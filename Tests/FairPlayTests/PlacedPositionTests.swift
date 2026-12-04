import FairPlay
import Rules
import Testing

@Suite("A placed move and the lock")
struct PlacedPositionTests {
    let t0 = ContinuousClock.now

    private func lock(_ policy: LockPolicy, _ knowledge: Knowledge) async -> FairPlayLock {
        let lock = FairPlayLock(policy: policy)
        await lock.update(knowledge, at: t0)
        return lock
    }

    private let listed = play(["e4", "e5"])
    /// Far enough from `listed` that the two never stand for each other under the position policy.
    private let placed = play(["d4", "d5", "c4", "c6", "Nc3", "Nf6"])
    private let board = play(["c4", "e5", "Nc3", "Nf6", "g3", "d5"])
    private let any = record(["d4", "d5"])

    @Test("A placed position stands under every policy", arguments: allPolicies)
    func placedStands(policy: LockPolicy) async {
        let lock = await lock(policy, known([game("a", at: listed)]))
        await lock.setPlacedPosition(gameID: "a", position: placed)
        #expect(refusal(await lock.evaluationPermit(for: placed, in: setUp(placed), at: t0)) != nil)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: setUp(placed), at: t0)) != nil)
        if policy != .lichess {
            #expect(refusal(await lock.viewingPermit(for: setUp(placed), at: t0)) != nil)
        }
        if policy == .position {
            #expect(refusal(await lock.viewingPermit(for: setUp(placed), at: t0)) == .standingPosition)
        }
    }

    @Test("A placed position is the only reason a record is refused under the position policy")
    func placedAloneDecides() async {
        let without = await lock(.position, known([game("a", at: placed)]))
        #expect(granted(await without.viewingPermit(for: setUp(listed), at: t0)))
        await without.setPlacedPosition(gameID: "a", position: listed)
        #expect(refusal(await without.viewingPermit(for: setUp(listed), at: t0)) == .standingPosition)
    }

    @Test("Clearing a placed position ends its standing and leaves the others", arguments: allPolicies)
    func clearing(policy: LockPolicy) async {
        let lock = await lock(policy, known([game("a", at: listed)]))
        await lock.setPlacedPosition(gameID: "a", position: placed)
        var changes = await lock.changes().makeAsyncIterator()
        await lock.clearPlacedPosition(gameID: "a")
        #expect(await changes.next() == .standingSetChanged)
        switch policy {
        case .position:
            #expect(granted(await lock.viewingPermit(for: setUp(placed), at: t0)))
            #expect(refusal(await lock.viewingPermit(for: setUp(listed), at: t0)) == .standingPosition)
        case .lichess:
            #expect(granted(await lock.evaluationPermit(for: placed, in: setUp(placed), at: t0)))
            #expect(refusal(await lock.evaluationPermit(for: listed, in: setUp(listed), at: t0)) == .gameInProgress)
        case .absolute:
            #expect(refusal(await lock.viewingPermit(for: any, at: t0)) == .gameInProgress)
        }
    }

    @Test("The listed and board positions still stand while a move is placed", arguments: bothPolicies + [.lichess])
    func othersStandWhilePlaced(policy: LockPolicy) async {
        let lock = await lock(policy, known([game("a", at: listed)]))
        await lock.setBoardPosition(gameID: "a", position: board)
        await lock.setPlacedPosition(gameID: "a", position: placed)
        switch policy {
        case .lichess:
            for position in [listed, board, placed] {
                #expect(refusal(await lock.evaluationPermit(for: position, in: setUp(position), at: t0)) == .gameInProgress)
            }
            #expect(granted(await lock.evaluationPermit(for: .start, in: any, at: t0)))
        default:
            for position in [listed, board, placed] {
                #expect(refusal(await lock.viewingPermit(for: setUp(position), at: t0)) != nil)
            }
        }
    }

    @Test("A placed position for a game the lock does not know closes everything", arguments: allPolicies)
    func unknownGame(policy: LockPolicy) async throws {
        let lock = await lock(policy, known([]))
        let view = try #require(try? await lock.viewingPermit(for: any, at: t0).get())
        let eval = try #require(try? await lock.evaluationPermit(for: .start, in: any, at: t0).get())
        await lock.setPlacedPosition(gameID: "ghost", position: placed)
        #expect(!view.isValid && !eval.isValid)
        #expect(refusal(await lock.viewingPermit(for: any, at: t0)) == .realTimeInProgress)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: any, at: t0)) == .realTimeInProgress)
        await lock.clearPlacedPosition(gameID: "ghost")
        #expect(granted(await lock.viewingPermit(for: any, at: t0)))
    }

    @Test("Signing out forgets a placed position")
    func signedOutForgets() async {
        let lock = await lock(.position, known([game("a", at: listed)]))
        await lock.setPlacedPosition(gameID: "a", position: placed)
        await lock.update(.signedOut, at: t0)
        await lock.update(known([]), at: t0.advanced(by: .seconds(1)))
        #expect(granted(await lock.viewingPermit(for: any, at: t0.advanced(by: .seconds(1)))))
    }
}
