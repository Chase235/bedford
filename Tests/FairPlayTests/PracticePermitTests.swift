import FairPlay
import Rules
import Testing

@Suite("Practice permit")
struct PracticePermitTests {
    private let moved = play(["e4"])

    @Test("Signed out, the practice permit is granted under every policy", arguments: allPolicies)
    func signedOut(policy: LockPolicy) async {
        let clock = HandClock()
        let lock = clock.lock(policy: policy)
        await lock.update(.signedOut, at: clock.now)
        #expect(granted(await lock.practicePermit(at: clock.now)))
    }

    @Test("A fresh list with no game in progress grants it under every policy", arguments: allPolicies)
    func emptyList(policy: LockPolicy) async {
        let clock = HandClock()
        let lock = clock.lock(policy: policy)
        await lock.update(known([]), at: clock.now)
        #expect(granted(await lock.practicePermit(at: clock.now)))
    }

    @Test("A correspondence game refuses it only under the absolute policy, and a real-time game under every policy", arguments: allPolicies)
    func anyGame(policy: LockPolicy) async {
        let clock = HandClock()
        let lock = clock.lock(policy: policy)
        let far = play(["d4", "d5", "c4", "e6", "Nc3", "Nf6", "Bg5", "Be7"])
        await lock.update(known([game("far", at: far)]), at: clock.now)
        if policy == .absolute {
            #expect(refusal(await lock.practicePermit(at: clock.now)) == .gameInProgress)
        } else {
            #expect(granted(await lock.practicePermit(at: clock.now)))
        }
        await lock.update(known([game("fast", at: far, realTime: true)]), at: clock.now)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .realTimeInProgress)
    }

    @Test("Beside a correspondence game, the permit allows positions far from it and refuses the game's own position and those within two plies", arguments: [LockPolicy.position])
    func positionByPosition(policy: LockPolicy) async throws {
        let clock = HandClock()
        let lock = clock.lock(policy: policy)
        let line = ["d4", "d5", "c4", "e6", "Nc3", "Nf6", "Bg5", "Be7"]
        let standing = play(line)
        await lock.update(known([game("corr", at: standing)]), at: clock.now)
        let permit = try (await lock.practicePermit(at: clock.now)).get()
        #expect(await permit.allows(play(["e4", "e5"])))
        #expect(!(await permit.allows(standing)))
        #expect(!(await permit.allows(play(Array(line.dropLast(2))))))
        #expect(!(await permit.allows(play(line + ["e3", "O-O"]))))
    }

    @Test("No list, a failed read, an old list, a list of fifty and an unreadable position refuse it", arguments: allPolicies)
    func unknownMeansClosed(policy: LockPolicy) async {
        let clock = HandClock()
        let lock = clock.lock(policy: policy)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .unknown("no list read yet"))
        await lock.update(.unknown("the last read failed"), at: clock.now)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .unknown("the last read failed"))
        await lock.update(known([]), at: clock.now)
        clock.advance(by: .seconds(301))
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .stale)
        await lock.update(.known(games: [], truncated: true), at: clock.now)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .truncatedList)
        await lock.update(known([game("blind", at: nil)]), at: clock.now)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .unreadablePosition)
    }

    @Test("A game on the board that the list does not hold, or a placed move, refuses it", arguments: allPolicies)
    func boardAndPlaced(policy: LockPolicy) async {
        let clock = HandClock()
        let lock = clock.lock(policy: policy)
        await lock.update(known([]), at: clock.now)
        await lock.setBoardPosition(gameID: "unlisted", position: moved)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .realTimeInProgress)
        await lock.clearBoardPosition(gameID: "unlisted")
        #expect(granted(await lock.practicePermit(at: clock.now)))
        await lock.setPlacedPosition(gameID: "unlisted", position: moved)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .realTimeInProgress)
    }

    @Test("The permit ends the moment a game starts, and its wait returns", arguments: allPolicies)
    func endsWhenAGameStarts(policy: LockPolicy) async throws {
        let clock = HandClock()
        let lock = clock.lock(policy: policy)
        await lock.update(known([]), at: clock.now)
        let permit = try (await lock.practicePermit(at: clock.now)).get()
        #expect(permit.isValid)
        let waiter = Task { await permit.untilEnded() }
        await lock.update(known([game("new", at: .start)]), at: clock.now)
        #expect(!permit.isValid)
        await waiter.value
        if policy == .absolute {
            #expect(refusal(await lock.practicePermit(at: clock.now)) == .gameInProgress)
        } else {
            let again = try (await lock.practicePermit(at: clock.now)).get()
            #expect(!(await again.allows(.start)))
        }
    }

    @Test("A signed-out permit ends when the player starts to sign in")
    func endsOnSignIn() async throws {
        let clock = HandClock()
        let lock = clock.lock(policy: .absolute)
        await lock.update(.signedOut, at: clock.now)
        let permit = try (await lock.practicePermit(at: clock.now)).get()
        #expect(permit.deadline == nil)
        await lock.update(.unknown("signing in"), at: clock.now)
        #expect(!permit.isValid)
        #expect(refusal(await lock.practicePermit(at: clock.now)) == .unknown("signing in"))
    }

    @Test("The permit ends when its list turns five minutes old or the read fails")
    func endsWithItsList() async throws {
        let clock = HandClock()
        let lock = clock.lock(policy: .absolute)
        await lock.update(known([]), at: clock.now)
        let aged = try (await lock.practicePermit(at: clock.now)).get()
        clock.advance(by: .seconds(299))
        #expect(aged.isValid)
        clock.advance(by: .seconds(2))
        #expect(!aged.isValid)

        await lock.update(known([]), at: clock.now)
        let failed = try (await lock.practicePermit(at: clock.now)).get()
        await lock.update(.unknown("the last read failed"), at: clock.now)
        #expect(!failed.isValid)
    }

    @Test("A read that finds the same empty list leaves the permit standing")
    func sameListKeepsIt() async throws {
        let clock = HandClock()
        let lock = clock.lock(policy: .absolute)
        await lock.update(known([]), at: clock.now)
        let permit = try (await lock.practicePermit(at: clock.now)).get()
        clock.advance(by: .seconds(10))
        await lock.update(known([]), at: clock.now)
        #expect(permit.isValid)
    }
}
