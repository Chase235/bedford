import FairPlay
import Foundation
import Rules
import Testing

@testable import Review

private func practicePermit(_ lock: FairPlayLock) async throws -> PracticePermit {
    switch await lock.practicePermit(at: .now) {
    case .success(let permit): return permit
    case .failure(let refusal): throw Fixture("practice permit refused: \(refusal)")
    }
}

private let engineURL = URL(fileURLWithPath: "/opt/homebrew/bin/stockfish")
/// Echoes what it is sent and never answers as an engine would, so a test can hold a process open with no engine installed.
private let silentURL = URL(fileURLWithPath: "/bin/cat")

@Suite("Engine opponent")
struct EngineOpponentTests {
    @Test("The engine opponent can only be built with a practice permit. A call without one does not compile")
    func needsAPermit() async throws {
        // The assignment fixes the whole signature. Dropping the permit or adding a way round it stops the build.
        let build: (PracticePermit, EngineLevel, URL) -> EngineOpponent = EngineOpponent.init(permit:level:executableURL:)
        _ = build
        // And under the absolute policy the lock makes no permit while any game stands.
        let lock = await openLock(policy: .absolute)
        try await startAnotherGame(lock)
        await #expect(throws: Refusal.gameInProgress) { try await lock.practicePermit(at: .now).get() }
    }

    @Test("Eight levels, each inside the engine's own Skill Level range, rising, and named as a machine")
    func levels() throws {
        #expect(EngineLevel(0) == nil)
        #expect(EngineLevel(9) == nil)
        let all = EngineLevel.range.compactMap(EngineLevel.init)
        #expect(all.count == 8)
        #expect(all.map(\.skill) == [0, 1, 2, 3, 7, 11, 16, 20])
        #expect(all.allSatisfy { (0...20).contains($0.skill) })
        #expect(all.map(\.moveTime) == [50, 100, 150, 200, 300, 400, 500, 1000])
        #expect(all.map(\.depth) == [5, 5, 5, 5, 5, 8, 13, 22])
        #expect(try #require(EngineLevel(3)).name == "Stockfish, level 3")
    }

    @Test("With an ended permit it answers nothing and starts no process")
    func endedPermit() async throws {
        let lock = await openLock()
        let permit = try await practicePermit(lock)
        try await startAnotherGame(lock)
        let opponent = EngineOpponent(permit: permit, level: try #require(EngineLevel(1)), executableURL: silentURL)
        #expect(await opponent.reply(start: .start, moves: []) == nil)
        #expect(await opponent.processIdentifier == nil)
    }

    @Test("With no engine at the path it answers nothing")
    func noEngine() async throws {
        let lock = await openLock()
        let opponent = EngineOpponent(
            permit: try await practicePermit(lock), level: try #require(EngineLevel(1)),
            executableURL: URL(fileURLWithPath: "/nonexistent/engine")
        )
        #expect(await opponent.reply(start: .start, moves: []) == nil)
        #expect(await !opponent.isRunning)
    }

    @Test("A game that starts ends the process within 100 ms, whatever the process is doing")
    func endedWithinBudget() async throws {
        let lock = await openLock()
        let opponent = EngineOpponent(
            permit: try await practicePermit(lock), level: try #require(EngineLevel(1)), executableURL: silentURL
        )
        let reply = Task { await opponent.reply(start: .start, moves: []) }
        #expect(await patiently { await opponent.processIdentifier != nil })
        let pid = try #require(await opponent.processIdentifier)
        #expect(isAlive(pid))
        try await startAnotherGame(lock)
        if QuietRun.isOn { #expect(await waitUntilGone(pid, within: 100)) } else { #expect(await waitUntilGone(pid, within: 5000)) }
        #expect(await reply.value == nil)
        #expect(await opponent.reply(start: .start, moves: []) == nil, "an ended opponent starts nothing again")
        #expect(await opponent.processIdentifier == nil)
    }

    @Test("A process that never answers is ended when patience runs out")
    func silentProcess() async throws {
        let lock = await openLock()
        let opponent = EngineOpponent(
            permit: try await practicePermit(lock), level: try #require(EngineLevel(1)), executableURL: silentURL,
            patience: .milliseconds(50)
        )
        #expect(await opponent.reply(start: .start, moves: []) == nil)
        #expect(await !opponent.isRunning)
    }

    @Test("The real engine answers with a legal move at the weakest and the strongest level", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func realReplies() async throws {
        let lock = await openLock()
        let e4 = try #require(Move(uci: "e2e4"))
        let afterE4 = try #require(Position.start.applying(e4))
        for number in [1, 8] {
            let opponent = EngineOpponent(
                permit: try await practicePermit(lock), level: try #require(EngineLevel(number)), executableURL: engineURL
            )
            let first = try #require(await opponent.reply(start: .start, moves: []))
            #expect(Position.start.legalMoves().contains(first))
            let second = try #require(await opponent.reply(start: .start, moves: [e4]))
            #expect(afterE4.legalMoves().contains(second))
            await opponent.end()
            #expect(await !opponent.isRunning)
        }
    }

    @Test("A game that starts ends the real engine within 100 ms", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func realEngineEnds() async throws {
        let lock = await openLock()
        let opponent = EngineOpponent(
            permit: try await practicePermit(lock), level: try #require(EngineLevel(8)), executableURL: engineURL
        )
        _ = try #require(await opponent.reply(start: .start, moves: []))
        let pid = try #require(await opponent.processIdentifier)
        // A search is running when the game starts.
        let thinking = Task { await opponent.reply(start: .start, moves: [Move(uci: "e2e4")!]) }
        await Task.yield()
        try await startAnotherGame(lock)
        if QuietRun.isOn { #expect(await waitUntilGone(pid, within: 100)) } else { #expect(await waitUntilGone(pid, within: 5000)) }
        #expect(await thinking.value == nil)
        #expect(await opponent.reply(start: .start, moves: []) == nil)
    }
}
