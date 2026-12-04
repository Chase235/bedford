import FairPlay
import Foundation
import Rules
import Testing

@testable import Review

let installed = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/stockfish")

func position(_ fen: String) throws -> Position {
    try #require(Position(fen: fen))
}

func next(_ stream: AsyncThrowingStream<Evaluation, Error>, within seconds: Double = 10) async throws -> Evaluation {
    try await withThrowingTaskGroup(of: Evaluation?.self) { group in
        group.addTask {
            var iterator = stream.makeAsyncIterator()
            return try await iterator.next()
        }
        group.addTask {
            // A guard for a process that never answers. A passing run never waits on it.
            try await Task.sleep(for: .seconds(seconds))
            return nil
        }
        defer { group.cancelAll() }
        guard let first = try await group.next(), let value = first else { throw Fixture("no evaluation in time") }
        return value
    }
}

func waitUntilGone(_ pid: Int32, within milliseconds: Int) async -> Bool {
    let end = ContinuousClock.now.advanced(by: .milliseconds(milliseconds))
    while isAlive(pid), ContinuousClock.now < end { await Task.yield() }
    return !isAlive(pid)
}

@Suite("Engine info lines")
struct InfoParserTests {
    // Lines recorded from the engine on 2026-11-28 with two lines asked for.
    private let mating = "info depth 8 seldepth 2 multipv 1 score mate 1 nodes 1374 nps 687000 hashfull 0 tbhits 0 time 2 pv d1d8"
    private let second = "info depth 8 seldepth 9 multipv 2 score cp 726 nodes 1374 nps 687000 hashfull 0 tbhits 0 time 2 pv d1a1 h7h6 a1b1"
    private let fen = "6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1"

    @Test("A mate score and a score in centipawns are read with depth, line number and moves")
    func scores() throws {
        let start = try position(fen)
        let one = try #require(EngineInfo(mating))
        #expect(one.depth == 8 && one.index == 1)
        #expect(one.score(whenMoving: .white) == .mate(1))
        #expect(one.line(from: start)?.moves.map(\.uci) == ["d1d8"])
        let two = try #require(EngineInfo(second))
        #expect(two.index == 2)
        #expect(two.line(from: start)?.score == .centipawns(726))
        #expect(two.line(from: start)?.moves.map(\.uci) == ["d1a1", "h7h6", "a1b1"])
    }

    @Test("Scores turn to White's side when Black is to move")
    func whiteSide() throws {
        let black = try position("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")
        let cp = try #require(EngineInfo("info depth 12 seldepth 18 multipv 1 score cp 30 nodes 9 nps 9 time 1 pv e7e5"))
        #expect(cp.line(from: black)?.score == .centipawns(-30))
        let mate = try #require(EngineInfo("info depth 12 multipv 1 score mate 3 pv e7e5"))
        #expect(mate.line(from: black)?.score == .mate(-3))
        let losing = try #require(EngineInfo("info depth 12 multipv 1 score mate -2 pv e7e5"))
        #expect(losing.line(from: black)?.score == .mate(2))
    }

    @Test("Lines without a usable score or line of play are skipped")
    func skipped() {
        #expect(EngineInfo("info string NNUE evaluation using nn.nnue enabled") == nil)
        #expect(EngineInfo("info depth 0 score mate 0") == nil)
        #expect(EngineInfo("info depth 5 currmove e2e4 currmovenumber 1") == nil)
        #expect(EngineInfo("info depth 9 seldepth 11 multipv 1 score cp 40 lowerbound nodes 1 pv e2e4") == nil)
        #expect(EngineInfo("info depth 9 seldepth 11 multipv 1 score cp 40 upperbound nodes 1 pv e2e4") == nil)
        #expect(EngineInfo("bestmove e2e4 ponder e7e5") == nil)
        #expect(EngineInfo("readyok") == nil)
    }

    @Test("A win-draw-loss field before the node count does not disturb the line")
    func wdl() throws {
        let line = try #require(EngineInfo("info depth 10 seldepth 14 multipv 1 score cp 35 wdl 40 950 10 nodes 5000 nps 1000000 hashfull 1 tbhits 0 time 5 pv e2e4 e7e5 g1f3"))
        #expect(line.depth == 10)
        #expect(line.line(from: .start)?.moves.count == 3)
    }

    @Test("The king onto its rook is read as a castling move, and a line stops at its first unreadable move")
    func castling() throws {
        let ready = try position("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        let castle = try #require(EngineInfo("info depth 3 multipv 1 score cp 0 pv e1h1 e8a8 zzzz a1a2"))
        #expect(castle.line(from: ready)?.moves.map(\.uci) == ["e1g1", "e8c8"])
    }
}

@Suite("The engine process", .serialized, .timeLimit(.minutes(1)))
struct EngineProcessTests {
    @Test("The handshake, the options and a stop before every go reach the engine in order")
    func commands() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let first = try await evaluationPermit(lock)
        let stream = await engine.evaluate(first, lines: 1)
        let evaluation = try await next(stream)
        #expect(evaluation.source == .engine)
        #expect(evaluation.score == .centipawns(25))
        #expect(evaluation.lines.first?.moves.map(\.uci) == ["e2e4", "e7e5"])

        let after = try position("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")
        let second = try await evaluationPermit(lock, position: after)
        let replaced = await engine.evaluate(second, lines: 1)
        let black = try await next(replaced)
        #expect(black.score == .centipawns(-25))

        let received = fake.received
        #expect(received.first == "uci")
        #expect(received.contains { $0.hasPrefix("setoption name Threads") })
        #expect(received.contains { $0.hasPrefix("setoption name Hash") })
        let goes = received.indices.filter { received[$0].hasPrefix("go") }
        #expect(goes.count == 2)
        var floor = -1
        for index in goes {
            let stops = received.indices.filter { received[$0] == "stop" && $0 > floor && $0 < index }
            #expect(!stops.isEmpty, "a stop goes before the go at line \(index)")
            floor = index
        }
        #expect(received.filter { $0 == "uci" }.count == 1)
        #expect(received.filter { $0.hasPrefix("position fen") } == [
            "position fen \(Position.start.fen)", "position fen \(after.fen)",
        ])
        await engine.stop()
    }

    @Test("Several lines are asked for and several come back, best first")
    func multipleLines() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let stream = await engine.evaluate(try await evaluationPermit(lock), lines: 3)
        let shown = try await next(stream)
        #expect(shown.lines.count == 3)
        #expect(shown.lines.map(\.score) == [.centipawns(25), .centipawns(24), .centipawns(23)])
        #expect(shown.score == .centipawns(25))
        #expect(fake.received.contains("setoption name MultiPV value 3"))
        await engine.stop()
    }

    @Test("A position the rules cannot read or play on is refused before anything is sent")
    func refused() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let mated = try position("rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3")
        let permit = try await evaluationPermit(lock, position: mated)
        var iterator = await engine.evaluate(permit).makeAsyncIterator()
        await #expect(throws: EvaluationError.positionRefused) { try await iterator.next() }
        #expect(fake.received.isEmpty)
        #expect(await engine.isRunning == false)
    }

    @Test("A permit that ends during analysis stops the engine within 100 ms and the stream ends with a reason")
    func permitEndsDuringAnalysis() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let permit = try await evaluationPermit(lock)
        let stream = await engine.evaluate(permit)
        _ = try await next(stream)
        let pid = try #require(await engine.processIdentifier)
        #expect(isAlive(pid))

        let began = ContinuousClock.now
        try await startAnotherGame(lock)
        var failure: Error?
        do { for try await _ in stream {} } catch { failure = error }
        let ended = began.duration(to: .now)
        #expect(failure as? EvaluationError == .permitEnded)
        if QuietRun.isOn { #expect(ended < .milliseconds(100), "the stream ended after \(ended)") }
        if QuietRun.isOn { #expect(await waitUntilGone(pid, within: 100), "the process was still alive") } else { #expect(await waitUntilGone(pid, within: 5000), "the process was still alive") }
        if QuietRun.isOn { #expect(began.duration(to: .now) < .milliseconds(150)) }
        #expect(await engine.isRunning == false)
    }

    @Test("A recorded gameStart event arriving during analysis ends the engine within 100 ms and empties the evaluation band")
    func gameStartEndsTheEngine() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock(policy: .absolute)
        let engine = Engine(executableURL: fake.url)
        let stream = await engine.evaluate(try await evaluationPermit(lock))
        var shown: Evaluation? = try await next(stream)
        #expect(shown != nil)
        let pid = try #require(await engine.processIdentifier)

        let began = ContinuousClock.now
        // The lock hears of the new game the way the app tells it: the list changes and the board holds its position.
        await lock.update(.known(games: [GameInProgress(id: "new", position: .start, isRealTime: true)], truncated: false), at: .now)
        await lock.setBoardPosition(gameID: "new", position: .start)
        do { for try await _ in stream {} } catch { shown = nil }
        #expect(shown == nil, "the band is emptied when the stream fails")
        if QuietRun.isOn { #expect(began.duration(to: .now) < .milliseconds(100)) }
        if QuietRun.isOn { #expect(await waitUntilGone(pid, within: 100)) } else { #expect(await waitUntilGone(pid, within: 5000)) }
        switch await lock.evaluationPermit(for: .start, in: try emptyRecord(), at: .now) {
        case .success: Issue.record("a permit was issued with a game in progress")
        case .failure: break
        }
    }

    @Test("The caller stopping the engine, or leaving the stream, ends the process")
    func callerStops() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        var stream: AsyncThrowingStream<Evaluation, Error>? = await engine.evaluate(try await evaluationPermit(lock))
        _ = try await next(try #require(stream))
        let pid = try #require(await engine.processIdentifier)
        stream = nil
        #expect(await waitUntilGone(pid, within: 500), "leaving the stream left the process running")

        let again = await engine.evaluate(try await evaluationPermit(lock))
        _ = try await next(again)
        let second = try #require(await engine.processIdentifier)
        #expect(second != pid)
        await engine.stop()
        #expect(await waitUntilGone(second, within: 500))
        var iterator = again.makeAsyncIterator()
        #expect(try await iterator.next() == nil)
    }

    @Test("A newer evaluation ends the older stream normally and keeps the one process")
    func replaced() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let older = await engine.evaluate(try await evaluationPermit(lock))
        _ = try await next(older)
        let pid = try #require(await engine.processIdentifier)
        let newer = await engine.evaluate(try await evaluationPermit(lock))
        _ = try await next(newer)
        #expect(await engine.processIdentifier == pid)
        var iterator = older.makeAsyncIterator()
        while let _ = try await iterator.next() {}
        await engine.stop()
    }

    @Test("Dropping the engine ends its process")
    func engineGoesAway() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        var engine: Engine? = Engine(executableURL: fake.url)
        let stream = await engine!.evaluate(try await evaluationPermit(lock))
        _ = try await next(stream)
        let pid = try #require(await engine!.processIdentifier)
        engine = nil
        #expect(await waitUntilGone(pid, within: 1000))
        withExtendedLifetime(stream) {}
    }

    @Test("An executable that cannot start fails the stream")
    func launchFails() async throws {
        let lock = await openLock()
        let engine = Engine(executableURL: URL(fileURLWithPath: "/nonexistent/engine"))
        var iterator = await engine.evaluate(try await evaluationPermit(lock)).makeAsyncIterator()
        await #expect(throws: EvaluationError.engineLaunchFailed) { try await iterator.next() }
    }

    @Test("An engine that exits mid-analysis fails the stream")
    func exits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("engine")
        try "#!/bin/zsh\nread a\nprint uciok\nread b\nprint readyok\nexit 3\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let lock = await openLock()
        let engine = Engine(executableURL: script)
        var iterator = await engine.evaluate(try await evaluationPermit(lock)).makeAsyncIterator()
        await #expect(throws: EvaluationError.engineExited) { try await iterator.next() }
    }

    @Test("The service answers from the cloud and never starts the engine when the cloud has the position")
    func serviceCloudFirst() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let body = #"{"fen":"x","knodes":1,"depth":30,"pvs":[{"moves":"e2e4","cp":20}]}"#
        let service = EvaluationService(cloud: cloud(body: body), engine: Engine(executableURL: fake.url))
        let stream = service.evaluate(try await evaluationPermit(lock))
        var all: [Evaluation] = []
        for try await evaluation in stream { all.append(evaluation) }
        #expect(all.map(\.source) == [.cloud])
        #expect(fake.received.isEmpty)
    }

    @Test("The service falls back to the engine on a cloud miss or a cloud failure")
    func serviceFallsBack() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let miss = EvaluationService(cloud: cloud(status: 404, body: "{}"), engine: engine)
        let first = try await next(miss.evaluate(try await evaluationPermit(lock)))
        #expect(first.source == .engine)
        let broken = EvaluationService(cloud: CloudEvaluator { _ in throw URLError(.notConnectedToInternet) }, engine: engine)
        let second = try await next(broken.evaluate(try await evaluationPermit(lock)))
        #expect(second.source == .engine)
        await engine.stop()
    }

    @Test("The service refuses a permit that has ended and ends the engine when its permit does")
    func serviceFollowsThePermit() async throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let lock = await openLock()
        let engine = Engine(executableURL: fake.url)
        let service = EvaluationService(cloud: cloud(status: 404, body: "{}"), engine: engine)
        let permit = try await evaluationPermit(lock)
        let stream = service.evaluate(permit)
        _ = try await next(stream)
        let pid = try #require(await engine.processIdentifier)
        try await startAnotherGame(lock)
        var failure: Error?
        do { for try await _ in stream {} } catch { failure = error }
        #expect(failure as? EvaluationError == .permitEnded)
        if QuietRun.isOn { #expect(await waitUntilGone(pid, within: 200)) } else { #expect(await waitUntilGone(pid, within: 5000)) }
        var late = service.evaluate(permit).makeAsyncIterator()
        await #expect(throws: EvaluationError.permitEnded) { try await late.next() }
    }
}

@Suite("The real engine", .serialized, .timeLimit(.minutes(1)))
struct RealEngineTests {
    private let path = URL(fileURLWithPath: "/opt/homebrew/bin/stockfish")

    @Test("The start position scores about level, from White's side, with a line of play", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func startPosition() async throws {
        let lock = await openLock()
        let engine = Engine(executableURL: path)
        let stream = await engine.evaluate(try await evaluationPermit(lock), lines: 2)
        var best: Evaluation?
        for try await evaluation in stream {
            best = evaluation
            if evaluation.depth >= 12 { break }
        }
        let shown = try #require(best)
        guard case .centipawns(let cp) = shown.score else {
            Issue.record("expected a centipawn score, got \(shown.score)")
            return
        }
        #expect((-80...120).contains(cp), "the start position scored \(cp)")
        #expect(shown.lines.count == 2)
        #expect(shown.lines.allSatisfy { !$0.moves.isEmpty })
        #expect(shown.source == .engine)
        let pid = try #require(await engine.processIdentifier)
        await engine.stop()
        #expect(await waitUntilGone(pid, within: 500))
    }

    @Test("Black far ahead with Black to move scores badly for White, and a mate is signed for the side that gives it", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func sideOfTheScore() async throws {
        let lock = await openLock()
        let engine = Engine(executableURL: path)
        let blackAhead = try position("rnb1kbnr/pppppppp/8/8/8/8/PPPPPPPP/4K3 b kq - 0 1")
        var stream = await engine.evaluate(try await evaluationPermit(lock, position: blackAhead))
        var shown = try await next(stream)
        for try await evaluation in stream {
            shown = evaluation
            if evaluation.depth >= 8 { break }
        }
        guard case .centipawns(let cp) = shown.score else {
            Issue.record("expected centipawns, got \(shown.score)")
            return
        }
        #expect(cp < -500, "White's side should be far behind, got \(cp)")

        let blackMates = try position("3r2k1/8/8/8/8/8/5PPP/6K1 b - - 0 1")
        stream = await engine.evaluate(try await evaluationPermit(lock, position: blackMates))
        var mate: Evaluation?
        for try await evaluation in stream {
            mate = evaluation
            if case .mate = evaluation.score { break }
            if evaluation.depth > 20 { break }
        }
        #expect(mate?.score == .mate(-1))
        #expect(mate?.lines.first?.moves.first?.uci == "d8d1")
        await engine.stop()
    }

    @Test("A permit that ends stops the real process within 100 ms", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func realPermitEnds() async throws {
        let lock = await openLock()
        let engine = Engine(executableURL: path)
        let stream = await engine.evaluate(try await evaluationPermit(lock))
        _ = try await next(stream)
        let pid = try #require(await engine.processIdentifier)
        let began = ContinuousClock.now
        try await startAnotherGame(lock)
        var failure: Error?
        do { for try await _ in stream {} } catch { failure = error }
        #expect(failure as? EvaluationError == .permitEnded)
        if QuietRun.isOn { #expect(await waitUntilGone(pid, within: 100)) } else { #expect(await waitUntilGone(pid, within: 5000)) }
        if QuietRun.isOn { #expect(began.duration(to: .now) < .milliseconds(100)) }
    }

    @Test("A real engine ends when its parent's pipe closes, so a crashed app leaves nothing behind", .enabled(if: installed, "needs /opt/homebrew/bin/stockfish"))
    func endsOnEndOfInput() async throws {
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = path
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data("uci\ngo infinite\n".utf8))
        try await Task.sleep(for: .milliseconds(300))
        #expect(process.isRunning)
        try input.fileHandleForWriting.close()
        #expect(await waitUntilGone(process.processIdentifier, within: 1000))
    }
}
