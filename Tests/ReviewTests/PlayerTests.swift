import FairPlay
import Foundation
import Rules
import Testing

@testable import Review

private let beat = Duration.seconds(2)

private func seconds(_ values: [Int?]) -> [Duration?] {
    values.map { $0.map { .seconds($0) } }
}

@Suite("Think times")
struct ThinkTimeTests {
    @Test("Think times come from the clocks alone and a missing clock borrows the beat")
    func thinkTimes() throws {
        let clocks = seconds([300, 300, 290, 295, 285, 290, 270, 280])
        let record = try shuffleRecord(plies: 8, clocks: clocks)
        let times = PGNPlayer.thinkTimes(for: record, beat: beat)
        #expect(times == [beat, beat, .seconds(10), .seconds(5), .seconds(5), .seconds(5), .seconds(15), .seconds(10)])
    }

    @Test("Full clocks give each side's own difference")
    func fullClocks() throws {
        let white = (0..<20).map { 3600 - 30 * $0 }
        let black = (0..<20).map { 3600 - 12 * $0 }
        let clocks = (0..<40).map { Duration.seconds($0 % 2 == 0 ? white[$0 / 2] : black[$0 / 2]) }
        let times = PGNPlayer.thinkTimes(for: try shuffleRecord(plies: 40, clocks: clocks), beat: beat)
        #expect(times.count == 40)
        #expect(times[0] == beat && times[1] == beat)
        for index in 2..<40 { #expect(times[index] == .seconds(index % 2 == 0 ? 30 : 12)) }
    }

    @Test("A clock missing mid-game borrows the beat for that move and the same side's next move only")
    func missingMidGame() throws {
        var clocks = seconds([300, 300, 290, 290, 280, 280, 270, 270, 260, 260])
        clocks[4] = nil
        let times = PGNPlayer.thinkTimes(for: try shuffleRecord(plies: 10, clocks: clocks), beat: beat)
        #expect(times[4] == beat)
        #expect(times[6] == beat)
        #expect(times[5] == .seconds(10))
        #expect(times[7] == .seconds(10))
        #expect(times[8] == .seconds(10))
    }

    @Test("A clock missing at the end borrows the beat for the last move alone")
    func missingAtEnd() throws {
        var clocks = seconds([300, 300, 290, 290, 280, 280, 270, 270])
        clocks[7] = nil
        let times = PGNPlayer.thinkTimes(for: try shuffleRecord(plies: 8, clocks: clocks), beat: beat)
        #expect(times[7] == beat)
        #expect(times[6] == .seconds(10))
        #expect(times[5] == .seconds(10))
    }

    @Test("An increment that begins at move 41 never makes a negative time, and a rise borrows the beat")
    func incrementAtMoveFortyOne() throws {
        var clocks: [Duration?] = []
        var white = 7200, black = 7200
        for ply in 0..<100 {
            let move = ply / 2 + 1
            if ply % 2 == 0 {
                white -= 10
                if move >= 41 { white += 30 }
                clocks.append(.seconds(white))
            } else {
                black -= 8
                if move >= 41 { black += 30 }
                clocks.append(.seconds(black))
            }
        }
        let times = PGNPlayer.thinkTimes(for: try shuffleRecord(plies: 100, clocks: clocks), beat: beat)
        #expect(times.allSatisfy { $0 >= .zero })
        for index in 2..<80 { #expect(times[index] == .seconds(index % 2 == 0 ? 10 : 8)) }
        for index in 80..<100 { #expect(times[index] == beat) }
    }

    @Test("A game with no clocks plays on the beat")
    func noClocks() throws {
        let record = try shuffleRecord(plies: 12)
        #expect(PGNPlayer.thinkTimes(for: record, beat: .seconds(3)) == Array(repeating: .seconds(3), count: 12))
        #expect(PGNPlayer.delays(for: record, pace: .beat(secondsPerMove: 0.5)) == Array(repeating: .milliseconds(500), count: 12))
    }

    @Test("Real time divides each think time by the multiplier and a beat ignores the clocks")
    func paceDelays() throws {
        let record = try shuffleRecord(plies: 6, clocks: seconds([300, 300, 280, 290, 250, 250]))
        let fast = PGNPlayer.delays(for: record, pace: .realTime(multiplier: 10))
        #expect(fast[2] == .seconds(2))
        #expect(fast[4] == .seconds(3))
        #expect(fast[0] == PGNPlayer.defaultBeat / 10)
        let flat = PGNPlayer.delays(for: record, pace: .beat(secondsPerMove: 1))
        #expect(flat == Array(repeating: .seconds(1), count: 6))
        #expect(PGNPlayer.delays(for: record, pace: .realTime(multiplier: 0)) == PGNPlayer.delays(for: record, pace: .realTime(multiplier: 1)))
    }
}

@Suite("The player", .timeLimit(.minutes(1)))
struct PlayerTests {
    private func player(
        plies: Int, clocks: [Duration?] = [], clock: ManualClock = ManualClock()
    ) async throws -> (PGNPlayer, ManualClock, FairPlayLock) {
        let lock = await openLock()
        let record = try shuffleRecord(plies: plies, clocks: clocks)
        let permit = try await viewingPermit(lock, record: record)
        return (PGNPlayer(permit: permit, lock: lock, clock: clock), clock, lock)
    }

    @Test("Stepping forward and back walks the record and stops at both ends")
    func stepping() async throws {
        let (player, _, _) = try await player(plies: 4, clocks: seconds([300, 300, 290, 285]))
        await player.seek(toPly: 0)
        let first = try #require(await player.forward())
        #expect(first.ply == 1)
        #expect(first.move.move.uci == "g1f3")
        #expect(first.whiteClock == .seconds(300))
        #expect(first.blackClock == nil)
        let second = try #require(await player.forward())
        #expect(second.blackClock == .seconds(300))
        _ = try #require(await player.forward())
        let fourth = try #require(await player.forward())
        #expect(fourth.whiteClock == .seconds(290))
        #expect(fourth.blackClock == .seconds(285))
        #expect(await player.forward() == nil)
        #expect(await player.ply == 4)
        let back = try #require(await player.back())
        #expect(back.ply == 3)
        #expect(back.position != fourth.position)
        await player.seek(toPly: 1)
        #expect(await player.back() == nil)
        #expect(await player.ply == 0)
        #expect(await player.position == .start)
        #expect(await player.back() == nil)
    }

    @Test("Seeking lands on any ply and clamps outside the game")
    func seeking() async throws {
        let (player, _, _) = try await player(plies: 10)
        let step = try #require(await player.seek(toPly: 7))
        #expect(step.ply == 7)
        #expect(await player.ply == 7)
        #expect(await player.seek(toPly: 99)?.ply == 10)
        #expect(await player.seek(toPly: -3) == nil)
        #expect(await player.ply == 0)
    }

    @Test("Playing on a beat steps once per beat against the start and does not drift")
    func playingOnABeat() async throws {
        let (player, clock, _) = try await player(plies: 6)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        await clock.settle(player: player)
        clock.advance(by: .milliseconds(1900))
        await clock.settle(player: player)
        #expect(await player.ply == 0)
        clock.advance(by: .milliseconds(600))
        await clock.settle(player: player)
        #expect(await player.ply == 1)
        // Late by half a beat, the next one still lands at 4 s and not at 4.5 s.
        clock.advance(by: .milliseconds(1500))
        await clock.settle(player: player)
        #expect(await player.ply == 2)
        clock.advance(by: .seconds(100))
        var plies: [Int] = []
        for await step in stream { plies.append(step.ply) }
        #expect(plies == [1, 2, 3, 4, 5, 6])
        #expect(await player.stopReason == .finished)
        #expect(await player.isPlaying == false)
    }

    @Test("Playing in real time waits each think time divided by the multiplier")
    func playingInRealTime() async throws {
        let clocks = seconds([300, 300, 290, 288, 280, 280])
        let (player, clock, _) = try await player(plies: 6, clocks: clocks)
        let stream = await player.play(pace: .realTime(multiplier: 2))
        await clock.settle(player: player)
        clock.advance(by: .seconds(1))
        await clock.settle(player: player)
        #expect(await player.ply == 1)
        clock.advance(by: .seconds(1))
        await clock.settle(player: player)
        #expect(await player.ply == 2)
        clock.advance(by: .seconds(4))
        await clock.settle(player: player)
        #expect(await player.ply == 2)
        clock.advance(by: .seconds(1))
        await clock.settle(player: player)
        #expect(await player.ply == 3)
        clock.advance(by: .seconds(1000))
        var last = 0
        for await step in stream { last = step.ply }
        #expect(last == 6)
    }

    @Test("A long game keeps its schedule: every late wake-up still lands on the start plus the beats owed")
    func noDriftOverALongGame() async throws {
        let (player, clock, _) = try await player(plies: 400)
        let stream = await player.play(pace: .beat(secondsPerMove: 1))
        await clock.settle(player: player)
        for jump in 1...40 {
            clock.advance(by: .milliseconds(1500))
            await clock.settle(player: player)
            #expect(await player.ply == jump * 3 / 2)
        }
        withExtendedLifetime(stream) {}
    }

    @Test("Pausing stops the stream and leaves no timer behind")
    func pausing() async throws {
        let (player, clock, _) = try await player(plies: 8)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        await clock.settle(player: player)
        #expect(clock.sleeperCount == 2)
        await player.pause()
        for await _ in stream {}
        #expect(await player.stopReason == .paused)
        #expect(await patiently { clock.sleeperCount == 0 })
        clock.advance(by: .seconds(60))
        #expect(await player.ply == 0)
    }

    @Test("Cancelling the reader ends playing at once")
    func cancelling() async throws {
        let (player, clock, _) = try await player(plies: 8)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        let reader = Task { for await _ in stream {} }
        await clock.settle(player: player)
        reader.cancel()
        await reader.value
        #expect(await patiently { await !player.isPlaying })
        #expect(await patiently { clock.sleeperCount == 0 })
        #expect(await player.isPlaying == false)
        #expect(await player.stopReason == .cancelled)
    }

    @Test("Stepping while playing pauses the play")
    func steppingPauses() async throws {
        let (player, clock, _) = try await player(plies: 8)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        await clock.settle(player: player)
        _ = await player.forward()
        for await _ in stream {}
        #expect(await player.stopReason == .paused)
        #expect(await player.ply == 1)
    }

    @Test("Playing resumes from where it paused")
    func resuming() async throws {
        let (player, clock, _) = try await player(plies: 4)
        var stream = await player.play(pace: .beat(secondsPerMove: 1))
        await clock.settle(player: player)
        clock.advance(by: .seconds(1))
        await clock.settle(player: player)
        await player.pause()
        for await _ in stream {}
        #expect(await player.ply == 1)
        stream = await player.play(pace: .beat(secondsPerMove: 1))
        clock.advance(by: .seconds(100))
        var plies: [Int] = []
        for await step in stream { plies.append(step.ply) }
        #expect(plies == [2, 3, 4])
    }

    @Test("A permit that ends stops playing with a reason")
    func permitEndsWhilePlaying() async throws {
        let (player, clock, lock) = try await player(plies: 8)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        await clock.settle(player: player)
        clock.advance(by: .seconds(2))
        await clock.settle(player: player)
        #expect(await player.ply == 1)
        try await startAnotherGame(lock)
        clock.advance(by: .seconds(2))
        var plies: [Int] = []
        for await step in stream { plies.append(step.ply) }
        #expect(plies == [1])
        #expect(await player.stopReason == .permitEnded)
        #expect(await player.ply == 1)
    }

    @Test("A permit that has ended refuses to step and refuses to play")
    func endedPermit() async throws {
        let (player, _, lock) = try await player(plies: 8)
        try await startAnotherGame(lock)
        #expect(await player.forward() == nil)
        #expect(await player.stopReason == .permitEnded)
        #expect(await player.ply == 0)
        let stream = await player.play(pace: .beat(secondsPerMove: 1))
        var count = 0
        for await _ in stream { count += 1 }
        #expect(count == 0)
        #expect(await player.stopReason == .permitEnded)
    }

    @Test("While playing the player holds two sleepers and nothing else: one for the next move, one for the age limit")
    func noPolling() async throws {
        let (player, clock, _) = try await player(plies: 8)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        await clock.settle(player: player)
        #expect(clock.sleeperCount == 2)
        // A long stretch of the manual clock below the next move wakes nothing.
        clock.advance(by: .milliseconds(1900))
        await letTasksRun()
        #expect(await player.ply == 0)
        #expect(clock.sleeperCount == 2)
        withExtendedLifetime(stream) {}
    }

    @Test("A lock change ends playing at once, with no clock movement at all")
    func lockChangeWakesAtOnce() async throws {
        let (player, clock, lock) = try await player(plies: 8)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        await clock.settle(player: player)
        try await startAnotherGame(lock)
        var steps = 0
        for await _ in stream { steps += 1 }
        #expect(steps == 0)
        #expect(await player.stopReason == .permitEnded)
    }

    @Test("The age limit ends playing when the clock reaches it and not before")
    func ageLimitWakesOnce() async throws {
        let time = HandClock()
        let lock = time.lock()
        await lock.update(.known(games: [], truncated: false), at: time.now)
        let record = try shuffleRecord(plies: 400)
        let permit = try #require(try? await lock.viewingPermit(for: record, at: time.now).get())
        #expect(permit.timeToDeadline == .seconds(300))
        let clock = ManualClock()
        let player = PGNPlayer(permit: permit, lock: lock, clock: clock)
        let stream = await player.play(pace: .beat(secondsPerMove: 8))
        await clock.settle(player: player)
        clock.advance(by: .seconds(299))
        time.advance(by: .seconds(299))
        await letTasksRun()
        #expect(await player.isPlaying)
        time.advance(by: .seconds(1))
        clock.advance(by: .seconds(1))
        var plies: [Int] = []
        for await step in stream { plies.append(step.ply) }
        #expect(await player.stopReason == .permitEnded)
        #expect(plies.count <= 37)
        #expect(!permit.isValid)
    }

    @Test("A permit with no age limit holds one sleeper while playing")
    func signedOutHoldsOneSleeper() async throws {
        let lock = FairPlayLock(policy: .lichess)
        await lock.update(.signedOut, at: .now)
        let record = try shuffleRecord(plies: 8)
        let permit = try #require(try? await lock.viewingPermit(for: record, at: .now).get())
        #expect(permit.deadline == nil)
        let clock = ManualClock()
        let player = PGNPlayer(permit: permit, lock: lock, clock: clock)
        let stream = await player.play(pace: .beat(secondsPerMove: 2))
        await clock.settle(player: player, sleepers: 1)
        #expect(clock.sleeperCount == 1)
        await player.pause()
        for await _ in stream {}
    }

    @Test("Playing a finished position ends at once as finished")
    func playingAtTheEnd() async throws {
        let (player, _, _) = try await player(plies: 2)
        await player.seek(toPly: 2)
        let stream = await player.play(pace: .beat(secondsPerMove: 1))
        for await _ in stream {}
        #expect(await player.stopReason == .finished)
    }
}
