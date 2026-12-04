import FairPlay
import Rules
import Testing

@Suite("A tried line and the lock")
struct TriedLineLockTests {
    let t0 = ContinuousClock.now

    private func lock(_ policy: LockPolicy, _ knowledge: Knowledge) async -> FairPlayLock {
        let lock = FairPlayLock(policy: policy)
        await lock.update(knowledge, at: t0)
        return lock
    }

    private let listed = play(["e4", "e5"])
    private let lineSans = ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6"]
    /// The positions after each tried move, from the third ply on: the line the player set down on the board.
    private var line: [Position] { Array(record(lineSans).positions.dropFirst(3)) }
    private let far = record(["d4", "d5", "c4", "c6", "Nc3", "Nf6"])

    @Test("A finished game that holds any tried position is refused both permits under the position policy")
    func everyTriedPositionStands() async {
        let lock = await lock(.position, known([game("a", at: listed)]))
        let deep = line.last!
        #expect(granted(await lock.viewingPermit(for: setUp(deep), at: t0)))
        #expect(granted(await lock.evaluationPermit(for: deep, in: setUp(deep), at: t0)))
        await lock.setTriedPositions(gameID: "a", positions: line)
        for position in line {
            #expect(refusal(await lock.viewingPermit(for: setUp(position), at: t0)) == .standingPosition)
            #expect(refusal(await lock.evaluationPermit(for: position, in: setUp(position), at: t0)) == .standingPosition)
        }
        let finished = record(lineSans + ["O-O", "Be7"])
        #expect(refusal(await lock.viewingPermit(for: finished, at: t0)) == .standingPosition)
        #expect(refusal(await lock.evaluationPermit(for: .start, in: finished, at: t0)) == .standingPosition)
    }

    @Test("Clearing the line releases the permits it closed")
    func clearingReleases() async {
        let lock = await lock(.position, known([game("a", at: listed)]))
        let deep = line.last!
        await lock.setTriedPositions(gameID: "a", positions: line)
        var changes = await lock.changes().makeAsyncIterator()
        await lock.clearTriedPositions(gameID: "a")
        #expect(await changes.next() == .standingSetChanged)
        #expect(granted(await lock.viewingPermit(for: setUp(deep), at: t0)))
        #expect(granted(await lock.evaluationPermit(for: deep, in: setUp(deep), at: t0)))
        #expect(refusal(await lock.viewingPermit(for: setUp(listed), at: t0)) == .standingPosition)
    }

    @Test("An empty line clears, and a shorter line drops the positions it no longer holds")
    func shorterLine() async {
        let lock = await lock(.position, known([game("a", at: listed)]))
        let deep = line.last!
        await lock.setTriedPositions(gameID: "a", positions: line)
        await lock.setTriedPositions(gameID: "a", positions: [line[0]])
        #expect(granted(await lock.viewingPermit(for: setUp(deep), at: t0)))
        #expect(refusal(await lock.viewingPermit(for: setUp(line[0]), at: t0)) == .standingPosition)
        await lock.setTriedPositions(gameID: "a", positions: [])
        #expect(granted(await lock.viewingPermit(for: far, at: t0)))
    }

    @Test("Under the absolute policy a line changes no answer")
    func absoluteIsUnchanged() async {
        let lock = await lock(.absolute, known([game("a", at: listed)]))
        let deep = line.last!
        func answers() async -> [Refusal?] {
            [
                refusal(await lock.viewingPermit(for: far, at: t0)),
                refusal(await lock.viewingPermit(for: setUp(deep), at: t0)),
                refusal(await lock.evaluationPermit(for: deep, in: setUp(deep), at: t0)),
                refusal(await lock.evaluationPermit(for: .start, in: far, at: t0)),
            ]
        }
        let before = await answers()
        #expect(before == [.gameInProgress, .gameInProgress, .gameInProgress, .gameInProgress])
        await lock.setTriedPositions(gameID: "a", positions: line)
        #expect(await answers() == before)
        await lock.clearTriedPositions(gameID: "a")
        #expect(await answers() == before)
    }

    @Test("A placed position still stands beside a line, and each clears alone")
    func placedStillWorks() async {
        let lock = await lock(.position, known([game("a", at: listed)]))
        let placed = far.positions.last!
        let deep = line.last!
        await lock.setPlacedPosition(gameID: "a", position: placed)
        await lock.setTriedPositions(gameID: "a", positions: line)
        #expect(refusal(await lock.viewingPermit(for: setUp(placed), at: t0)) == .standingPosition)
        #expect(refusal(await lock.viewingPermit(for: setUp(deep), at: t0)) == .standingPosition)
        await lock.clearTriedPositions(gameID: "a")
        #expect(refusal(await lock.viewingPermit(for: setUp(placed), at: t0)) == .standingPosition)
        #expect(granted(await lock.viewingPermit(for: setUp(deep), at: t0)))
        await lock.clearPlacedPosition(gameID: "a")
        #expect(granted(await lock.viewingPermit(for: setUp(placed), at: t0)))
    }

    @Test("A line ends the permits issued before it", arguments: allPolicies)
    func lineEndsPermits(policy: LockPolicy) async throws {
        let lock = await lock(policy, known([]))
        let view = try #require(try? await lock.viewingPermit(for: far, at: t0).get())
        let eval = try #require(try? await lock.evaluationPermit(for: .start, in: far, at: t0).get())
        await lock.setTriedPositions(gameID: "ghost", positions: line)
        #expect(!view.isValid && !eval.isValid)
        #expect(refusal(await lock.viewingPermit(for: far, at: t0)) == .realTimeInProgress)
        await lock.clearTriedPositions(gameID: "ghost")
        #expect(granted(await lock.viewingPermit(for: far, at: t0)))
    }

    @Test("Signing out forgets a line")
    func signedOutForgets() async {
        let lock = await lock(.position, known([game("a", at: listed)]))
        await lock.setTriedPositions(gameID: "a", positions: line)
        await lock.update(.signedOut, at: t0)
        await lock.update(known([]), at: t0.advanced(by: .seconds(1)))
        #expect(granted(await lock.viewingPermit(for: setUp(line.last!), at: t0.advanced(by: .seconds(1)))))
    }

    @Test("A line told to a signed out lock is ignored, so a late call cannot close the lock after sign out")
    func lateLineAfterSignOut() async {
        let lock = await lock(.absolute, .signedOut)
        await lock.setTriedPositions(gameID: "ghost", positions: [line[0]])
        await lock.update(known([]), at: t0.advanced(by: .seconds(1)))
        #expect(granted(await lock.viewingPermit(for: far, at: t0.advanced(by: .seconds(1)))))
    }
}
