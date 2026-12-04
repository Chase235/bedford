import FairPlay
import Foundation
import Rules
import Synchronization
import Testing

@testable import Review

/// A zsh script engine with a log of what it was sent and a file holding its pid.
private struct ScriptEngine {
    let folder: URL
    let url: URL
    let log: URL
    let pidFile: URL

    init(_ body: String) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("script-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("engine")
        log = folder.appendingPathComponent("received.txt")
        pidFile = folder.appendingPathComponent("pid")
        let script = "#!/bin/zsh\nzmodload zsh/zselect\nprint $$ > '\(pidFile.path)'\n" + body
            .replacingOccurrences(of: "LOG", with: "'\(log.path)'")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    var received: [String] {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func pid() async -> Int32? {
        var found: Int32?
        _ = await patiently {
            guard let text = try? String(contentsOf: pidFile, encoding: .utf8) else { return false }
            found = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
            return found != nil
        }
        return found
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

private func waitFor(_ condition: () async -> Bool) async -> Bool {
    await patiently(condition)
}

private func failure(of stream: AsyncThrowingStream<Evaluation, Error>) async -> Error? {
    do { for try await _ in stream {} } catch { return error }
    return nil
}

@Suite("Engine ends with its permit", .serialized, .timeLimit(.minutes(1)))
struct EngineOrphanTests {
    @Test("A call with an ended permit while another search runs ends the process")
    func endedPermitEndsTheRunningSearch() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let first = try await evaluationPermit(lock)
        let second = try await evaluationPermit(lock)
        // Held to the end: a dropped stream stops its search, and under load that can end the process before its
        // identifier is read.
        let running = await engine.evaluate(first)
        _ = try await next(running)
        let pid = try #require(await engine.processIdentifier)
        try await startAnotherGame(lock)
        var iterator = await engine.evaluate(second).makeAsyncIterator()
        await #expect(throws: EvaluationError.permitEnded) { try await iterator.next() }
        #expect(await waitUntilGone(pid, within: 500), "the old engine kept running")
        #expect(await engine.isRunning == false)
        withExtendedLifetime(running) {}
    }

    @Test("A refused position while another search runs ends the process")
    func refusedPositionEndsTheRunningSearch() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let running = await engine.evaluate(try await evaluationPermit(lock))
        _ = try await next(running)
        let pid = try #require(await engine.processIdentifier)
        defer { withExtendedLifetime(running) {} }
        let mated = try position("rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3")
        var iterator = await engine.evaluate(try await evaluationPermit(lock, position: mated)).makeAsyncIterator()
        await #expect(throws: EvaluationError.positionRefused) { try await iterator.next() }
        #expect(await waitUntilGone(pid, within: 500))
        #expect(await engine.isRunning == false)
    }

    @Test("An evaluation buffered before the permit ended is not delivered after")
    func bufferedEvaluationIsDropped() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let stream = await engine.evaluate(try await evaluationPermit(lock))
        #expect(await waitFor({ await engine.processIdentifier != nil }))
        let pid = try #require(await engine.processIdentifier)
        #expect(await waitFor({ await engine.delivered > 0 }))
        try await startAnotherGame(lock)
        var iterator = stream.makeAsyncIterator()
        await #expect(throws: EvaluationError.permitEnded) { try await iterator.next() }
        #expect(try await iterator.next() == nil)
        #expect(await waitUntilGone(pid, within: 500))
    }

    @Test("A service answer buffered before the permit ended is not delivered after")
    func bufferedCloudAnswerIsDropped() async throws {
        let lock = await openLock()
        let body = #"{"fen":"x","knodes":1,"depth":30,"pvs":[{"moves":"e2e4","cp":20}]}"#
        let fake = try FakeEngine()
        defer { fake.remove() }
        let log = CloudLog()
        let service = EvaluationService(cloud: cloud(body: body, log: log), engine: Engine(executableURL: fake.url))
        let stream = service.evaluate(try await evaluationPermit(lock))
        #expect(await patiently { log.requests.count == 1 })
        await letTasksRun()
        try await startAnotherGame(lock)
        var iterator = stream.makeAsyncIterator()
        await #expect(throws: EvaluationError.permitEnded) { try await iterator.next() }
    }

    @Test("Two services sharing one engine leave one process, and the older stream ends normally")
    func sharedEngine() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let one = EvaluationService(cloud: cloud(status: 404, body: "{}"), engine: engine)
        let two = EvaluationService(cloud: cloud(status: 404, body: "{}"), engine: engine)
        let older = one.evaluate(try await evaluationPermit(lock))
        _ = try await next(older)
        let pid = try #require(await engine.processIdentifier)
        let newer = two.evaluate(try await evaluationPermit(lock))
        _ = try await next(newer)
        #expect(await engine.processIdentifier == pid)
        #expect(await failure(of: older) == nil)
        #expect(fake.received.filter { $0 == "uci" }.count == 1)
        await engine.stop()
        #expect(await waitUntilGone(pid, within: 500))
    }

    @Test("An engine that never says uciok fails the stream with a timeout and is killed")
    func silentEngine() async throws {
        let script = try ScriptEngine("while read -r line; do :; done\n")
        defer { script.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: script.url, handshakeTimeout: .milliseconds(200))
        var iterator = await engine.evaluate(try await evaluationPermit(lock)).makeAsyncIterator()
        await #expect(throws: EvaluationError.engineTimedOut) { try await iterator.next() }
        let pid = try #require(await script.pid())
        #expect(await waitUntilGone(pid, within: 500))
        #expect(await engine.isRunning == false)
    }

    @Test("An engine that never answers a stop with bestmove fails the next search with a timeout")
    func stopNotAnswered() async throws {
        let script = try ScriptEngine("""
        while read -r line; do
          print -r -- "$line" >> LOG
          case $line in uci) print uciok;; isready) print readyok;; esac
        done

        """)
        defer { script.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: script.url, handshakeTimeout: .milliseconds(300))
        let older = await engine.evaluate(try await evaluationPermit(lock))
        #expect(await waitFor({ script.received.contains("go infinite") }))
        var iterator = await engine.evaluate(try await evaluationPermit(lock)).makeAsyncIterator()
        await #expect(throws: EvaluationError.engineTimedOut) { try await iterator.next() }
        #expect(await failure(of: older) == nil)
        let pid = try #require(await script.pid())
        #expect(await waitUntilGone(pid, within: 500))
    }

    @Test("A stop while the engine is still starting ends the process and the stream")
    func stopDuringLaunch() async throws {
        let script = try ScriptEngine("""
        read -r a
        zselect -t 100
        print uciok
        while read -r line; do :; done

        """)
        defer { script.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: script.url)
        let stream = await engine.evaluate(try await evaluationPermit(lock))
        let pid = try #require(await script.pid())
        await engine.stop()
        #expect(await failure(of: stream) == nil)
        #expect(await waitUntilGone(pid, within: 1000))
        #expect(await engine.isRunning == false)
    }
}

@Suite("Engine pipe", .serialized, .timeLimit(.minutes(1)))
struct EnginePipeTests {
    @Test("The child exits when the pipe Engine owns closes")
    func closingTheInputEndsTheChild() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let process = try EngineProcess(executableURL: fake.url)
        let pid = process.processIdentifier
        process.send("uci")
        #expect(isAlive(pid))
        process.closeInput()
        #expect(await waitUntilGone(pid, within: 2000))
        withExtendedLifetime(process) {}
    }

    @Test("The real engine exits when the pipe Engine owns closes", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func realEngineEndsOnClose() async throws {
        let process = try EngineProcess(executableURL: URL(fileURLWithPath: "/opt/homebrew/bin/stockfish"))
        let pid = process.processIdentifier
        process.send("uci")
        process.send("go infinite")
        // The real engine has no event to wait on, so this waits on the process itself.
        try await Task.sleep(for: .milliseconds(200))
        process.closeInput()
        #expect(await waitUntilGone(pid, within: 2000))
        withExtendedLifetime(process) {}
    }

    @Test("Positions the rules refuse never reach an engine")
    func craftedPositions() throws {
        let crafted = [
            "8/8/8/3kK3/8/8/8/8 w - - 0 1",
            "8/8/8/8/8/8/8/8 w - - 0 1",
            "4k3/8/8/8/8/8/8/P3K3 w - - 0 1",
            "4k3/8/8/8/8/8/8/4K3 w KQkq - 0 1",
            "4k3/8/8/8/8/8/8/4K3 w - e3 0 1",
            "4k3/8/8/8/8/8/8/4K3 w - - 0 1\nquit",
        ]
        for fen in crafted { #expect(Position(fen: fen) == nil, "\(fen) was accepted") }
    }

    @Test("A position with no legal move is refused on the real engine path without a launch", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func stalemateRefused() async throws {
        let lock = await openLock()
        let engine = Engine(executableURL: URL(fileURLWithPath: "/opt/homebrew/bin/stockfish"))
        let stalemate = try position("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
        var iterator = await engine.evaluate(try await evaluationPermit(lock, position: stalemate)).makeAsyncIterator()
        await #expect(throws: EvaluationError.positionRefused) { try await iterator.next() }
        #expect(await engine.isRunning == false)
    }
}

@Suite("Cloud cache and requests", .timeLimit(.minutes(1)))
struct CloudFixTests {
    private let answer = #"{"fen":"x","knodes":1,"depth":30,"pvs":[{"moves":"e2e4","cp":20}]}"#

    @Test("Under the position policy a cached answer is refused a new permit and discarded when the standing set changes")
    func positionPolicy() async throws {
        let lock = await openLock(policy: .position)
        let permit = try await evaluationPermit(lock)
        let evaluator = cloud(body: answer)
        let follower = await evaluator.follow(lock)
        defer { follower.cancel() }
        _ = try await evaluator.evaluate(permit)
        #expect(evaluator.cache.count == 1)
        await lock.update(.known(games: [GameInProgress(id: "g", position: .start, isRealTime: false)], truncated: false), at: .now)
        let refused = await lock.evaluationPermit(for: .start, in: try emptyRecord(), at: .now)
        guard case .failure = refused else {
            Issue.record("a permit was issued for a standing position")
            return
        }
        #expect(await waitFor({ evaluator.cache.count == 0 }), "the cached answer stayed")
        #expect(evaluator.cache.read(permit, lines: 1).isMiss)
    }

    @Test("The follower is subscribed when follow returns")
    func followSubscribesFirst() async throws {
        let lock = await openLock()
        let evaluator = cloud(body: answer)
        let follower = await evaluator.follow(lock)
        #expect(await lock.listenerCount == 1)
        _ = try await evaluator.evaluate(try await evaluationPermit(lock))
        try await startAnotherGame(lock)
        #expect(await waitFor({ evaluator.cache.count == 0 }))
        follower.cancel()
    }

    @Test("Dropping the follower ends the subscription")
    func followerDropped() async throws {
        let lock = await openLock()
        func subscribe() async { _ = await cloud(body: answer).follow(lock) }
        await subscribe()
        #expect(await waitFor({ await lock.listenerCount == 0 }))
    }

    @Test("Two requests for one position made together send one request")
    func coalesced() async throws {
        let lock = await openLock()
        let log = CloudLog()
        let open = Mutex(false)
        let evaluator = cloud(body: answer, log: log) {
            while !open.withLock({ $0 }) { await Task.yield() }
        }
        let one = try await evaluationPermit(lock), two = try await evaluationPermit(lock)
        async let first = evaluator.evaluate(one)
        async let second = evaluator.evaluate(two)
        #expect(await patiently { log.requests.count == 1 })
        await letTasksRun()
        open.withLock { $0 = true }
        let (a, b) = try await (first, second)
        #expect(a != nil && a == b)
        #expect(log.requests.count == 1)
    }

    @Test("A coalesced reader whose permit ended gets no answer")
    func coalescedEnded() async throws {
        let lock = await openLock()
        let open = Mutex(false)
        let log = CloudLog()
        let evaluator = cloud(body: answer, log: log) {
            while !open.withLock({ $0 }) { await Task.yield() }
        }
        let one = try await evaluationPermit(lock)
        let pending = Task { try await evaluator.evaluate(one) }
        #expect(await patiently { log.requests.count == 1 })
        try await startAnotherGame(lock)
        open.withLock { $0 = true }
        await #expect(throws: EvaluationError.permitEnded) { try await pending.value }
        #expect(evaluator.cache.count == 0)
    }

    @Test("The cache holds a bounded number of entries")
    func capped() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let cache = EvaluationCache(limit: 3)
        for lines in 1...5 { cache.store(nil, for: permit, lines: lines) }
        #expect(cache.count == 3)
    }
}

private extension EvaluationCache.Lookup {
    var isMiss: Bool {
        if case .miss = self { return true }
        return false
    }
}

@Suite("Player after the permit ends", .timeLimit(.minutes(1)))
struct PlayerEndedTests {
    private func player(plies: Int = 6) async throws -> (PGNPlayer, FairPlayLock) {
        let lock = await openLock()
        let permit = try await viewingPermit(lock, record: try shuffleRecord(plies: plies))
        return (PGNPlayer(permit: permit, lock: lock, clock: ManualClock()), lock)
    }

    @Test("A paused player shows nothing once the permit ends")
    func readsGoEmpty() async throws {
        let (player, lock) = try await player()
        await player.seek(toPly: 3)
        #expect(player.isOpen)
        #expect(await player.current != nil)
        #expect(await player.moveCount == 6)
        try await startAnotherGame(lock)
        #expect(player.isOpen == false)
        #expect(await player.current == nil)
        #expect(await player.position == .start)
        #expect(await player.moveCount == 0)
        #expect(await player.stopReason == .permitEnded)
    }

    @Test("A read after the permit ended stops a play in progress")
    func readStopsPlay() async throws {
        let (player, lock) = try await player()
        let stream = await player.play(pace: .beat(secondsPerMove: 8))
        try await startAnotherGame(lock)
        #expect(await player.current == nil)
        for await _ in stream {}
        #expect(await player.stopReason == .permitEnded)
        #expect(await player.isPlaying == false)
    }

    @Test("A move says whether it moved, reached the start, or was refused")
    func outcomes() async throws {
        let (player, lock) = try await player(plies: 4)
        guard case .moved(let step) = await player.move(toPly: 2) else {
            Issue.record("expected a move")
            return
        }
        #expect(step.ply == 2)
        #expect(await player.move(toPly: 0) == .atStart)
        #expect(await player.move(toPly: -1) == .refused)
        #expect(await player.move(toPly: 99) != .refused)
        #expect(await player.move(toPly: 99) == .refused)
        try await startAnotherGame(lock)
        #expect(await player.move(toPly: 1) == .refused)
    }

    @Test("Delays clamp to the speed control's range and never trap")
    func delaysClamp() throws {
        let record = try shuffleRecord(plies: 4)
        let slowest = PGNPlayer.delays(for: record, pace: .realTime(multiplier: 1))
        for odd in [1e-30, -5, 0, .nan, -.infinity] {
            #expect(PGNPlayer.delays(for: record, pace: .realTime(multiplier: odd)) == slowest)
        }
        let fastest = PGNPlayer.delays(for: record, pace: .realTime(multiplier: 256))
        for big in [1e30, .infinity] {
            #expect(PGNPlayer.delays(for: record, pace: .realTime(multiplier: big)) == fastest)
        }
        let eight = Array(repeating: Duration.seconds(8), count: 4)
        for big in [1e30, .infinity] {
            #expect(PGNPlayer.delays(for: record, pace: .beat(secondsPerMove: big)) == eight)
        }
        let eighth = Array(repeating: Duration.milliseconds(125), count: 4)
        for small in [0, -3, 1e-30, -.infinity] {
            #expect(PGNPlayer.delays(for: record, pace: .beat(secondsPerMove: small)) == eighth)
        }
        #expect(PGNPlayer.delays(for: record, pace: .beat(secondsPerMove: .nan)) == Array(repeating: .seconds(2), count: 4))
    }
}
