import FairPlay
import Foundation
@testable import Game
import Lichess
import Rules

/// A game stream and a set of calls that a test controls.
final class FakeWire: GameWire, @unchecked Sendable {
    typealias Stream = AsyncThrowingStream<GameStreamEvent, Error>

    private let lock = NSLock()
    private var channels: [Int: (stream: Stream, continuation: Stream.Continuation)] = [:]
    private var opened = 0
    private var recorded: [String] = []
    private var handler: @Sendable (String) async throws -> Void = { _ in }

    var opens: Int { lock.withLock { opened } }
    var calls: [String] { lock.withLock { recorded } }

    func onMove(_ body: @escaping @Sendable (String) async throws -> Void) {
        lock.withLock { handler = body }
    }

    private func channel(_ index: Int) -> (stream: Stream, continuation: Stream.Continuation) {
        lock.withLock {
            if let held = channels[index] { return held }
            let made = Stream.makeStream()
            channels[index] = (made.stream, made.continuation)
            return channels[index]!
        }
    }

    func feed(_ event: GameStreamEvent, on index: Int = 0) {
        channel(index).continuation.yield(event)
    }

    func finish(on index: Int = 0, throwing error: Error? = nil) {
        channel(index).continuation.finish(throwing: error)
    }

    func gameStream(id: String) async -> Stream {
        let index = lock.withLock { () -> Int in
            defer { opened += 1 }
            return opened
        }
        return channel(index).stream
    }

    func playMove(gameID: String, uci: String) async throws {
        let body = lock.withLock { () -> @Sendable (String) async throws -> Void in
            recorded.append("move \(uci)")
            return handler
        }
        try await body(uci)
    }

    func draw(gameID: String, accept: Bool) async throws { note("draw \(accept ? "yes" : "no")") }
    func takeback(gameID: String, accept: Bool) async throws { note("takeback \(accept ? "yes" : "no")") }
    func resign(gameID: String) async throws { note("resign") }
    func abort(gameID: String) async throws { note("abort") }

    private func note(_ text: String) {
        lock.withLock { recorded.append(text) }
    }
}

/// One-shot gate a test opens when it wants a held call to go on.
actor Gate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if open { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        open = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Value
    init(_ value: Value) { held = value }
    var value: Value {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
}

/// Reads a game's snapshots into a list a test can wait on, in order.
final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [GameSnapshot] = []
    private var cursor = 0
    private var done = false
    private var task: Task<Void, Never>?

    init(_ stream: AsyncStream<GameSnapshot>) {
        task = Task { [self] in
            for await snapshot in stream { lock.withLock { items.append(snapshot) } }
            lock.withLock { done = true }
        }
    }

    deinit { task?.cancel() }

    func cancel() { task?.cancel() }

    var all: [GameSnapshot] { lock.withLock { items } }
    var last: GameSnapshot? { lock.withLock { items.last } }
    var finished: Bool { lock.withLock { done } }

    /// The next snapshot after the last one taken that satisfies `matches`.
    @discardableResult
    func next(where matches: (GameSnapshot) -> Bool = { _ in true }) async -> GameSnapshot {
        var found: GameSnapshot?
        _ = await patiently {
            found = lock.withLock {
                guard let index = items[cursor...].firstIndex(where: matches) else { return nil }
                cursor = index + 1
                return items[index]
            }
            return found != nil
        }
        guard let found else { fatalError("no matching snapshot arrived") }
        return found
    }

    /// True when the stream ends within the wait.
    func waitForEnd() async -> Bool {
        await patiently { finished }
    }
}

func settle(_ check: @autoclosure () -> Bool) async -> Bool {
    await patiently { check() }
}

/// Gives other tasks the thread until `check` holds. It never sleeps: the bound only ends a run that cannot pass.
func patiently(_ check: () async -> Bool) async -> Bool {
    let end = ContinuousClock.now.advanced(by: .seconds(15))
    while ContinuousClock.now < end {
        if await check() { return true }
        await Task.yield()
    }
    return await check()
}

/// Lets queued work on other tasks run, for a test that asserts nothing more happens.
func letTasksRun() async {
    for _ in 0..<200 { await Task.yield() }
}


/// Game stream lines, decoded through the real decoder.
enum Lines {
    static func full(
        _ moves: String = "", status: String = "started", winner: String? = nil, realTime: Bool = true,
        wtime: Int = 300_000, btime: Int = 300_000, wdraw: Bool = false, bdraw: Bool = false,
        wtakeback: Bool = false, btakeback: Bool = false, variant: String = "standard", fen: String = "startpos"
    ) -> GameStreamEvent {
        let timing = realTime ? #""clock":{"initial":300000,"increment":0},"# : #""daysPerTurn":3,"#
        let json = """
        {"id":"qP8XaFtN","variant":{"key":"\(variant)","name":"Standard","short":"Std"},"speed":"blitz","perf":{"name":"Blitz"},\
        "rated":false,"createdAt":1793058022546,"white":{"id":"kenneth","name":"Kenneth","title":null,"rating":566},\
        "black":{"id":"salma","name":"Salma","title":null,"rating":662},"initialFen":"\(fen)",\(timing)"type":"gameFull",\
        "state":\(stateJSON(moves, status, winner, wtime, btime, wdraw, bdraw, wtakeback, btakeback))}
        """
        return decode(json)
    }

    static func state(
        _ moves: String, status: String = "started", winner: String? = nil, wtime: Int = 300_000,
        btime: Int = 300_000, wdraw: Bool = false, bdraw: Bool = false, wtakeback: Bool = false, btakeback: Bool = false
    ) -> GameStreamEvent {
        decode(stateJSON(moves, status, winner, wtime, btime, wdraw, bdraw, wtakeback, btakeback))
    }

    private static func stateJSON(
        _ moves: String, _ status: String, _ winner: String?, _ wtime: Int, _ btime: Int,
        _ wdraw: Bool, _ bdraw: Bool, _ wtakeback: Bool, _ btakeback: Bool
    ) -> String {
        var extra = ""
        if let winner { extra += #","winner":"\#(winner)""# }
        if wdraw { extra += #","wdraw":true"# }
        if bdraw { extra += #","bdraw":true"# }
        if wtakeback { extra += #","wtakeback":true"# }
        if btakeback { extra += #","btakeback":true"# }
        return #"{"type":"gameState","moves":"\#(moves)","wtime":\#(wtime),"btime":\#(btime),"winc":0,"binc":0,"status":"\#(status)"\#(extra)}"#
    }

    static func decode(_ json: String) -> GameStreamEvent {
        try! JSONDecoder().decode(GameStreamEvent.self, from: Data(json.utf8))
    }

    static func fixture(_ name: String) -> GameStreamEvent {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).json")
        return try! JSONDecoder().decode(GameStreamEvent.self, from: Data(contentsOf: url))
    }
}

func mv(_ uci: String) -> Move { Move(uci: uci)! }

func position(after moves: String, from start: Position = .start) -> Position {
    var current = start
    for text in moves.split(separator: " ") { current = current.applying(UCI.normalize(String(text), in: current)!)! }
    return current
}

struct Rig {
    let wire: FakeWire
    let lock: FairPlayLock
    let game: LichessGame
    let seen: Collector
}

func rig(side: Side = .white, now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) -> Rig {
    let wire = FakeWire()
    let lock = FairPlayLock(policy: .lichess)
    let game = LichessGame(gameID: "qP8XaFtN", wire: wire, lock: lock, playerSide: side, now: now)
    return Rig(wire: wire, lock: lock, game: game, seen: Collector(game.snapshots))
}

/// The lock as it stands after a list that holds this game at an unrelated position, so only the game's own entries decide.
func primeLock(_ lock: FairPlayLock) async {
    await lock.update(
        .known(games: [GameInProgress(id: "qP8XaFtN", position: position(after: "a2a3"), isRealTime: false)], truncated: false),
        at: .now
    )
}

enum Probe { case granted, refused(Refusal) }

func probe(_ lock: FairPlayLock, _ at: Position) async -> Probe {
    let record = try! GameRecord(tags: [:], start: at, moves: [])
    switch await lock.evaluationPermit(for: at, in: record, at: .now) {
    case .success: return .granted
    case .failure(let refusal): return .refused(refusal)
    }
}

func isRefused(_ probe: Probe, _ expected: Refusal) -> Bool {
    if case .refused(let refusal) = probe { return refusal == expected }
    return false
}

func isGranted(_ probe: Probe) -> Bool {
    if case .granted = probe { return true }
    return false
}

/// Holds a game inside its lock call until released, and says when it got there.
final class LockHold: @unchecked Sendable {
    let reached = Box(0)
    private let gate = Gate()

    func install(on game: LichessGame) async {
        await game.setLockPause { [self] in
            reached.value += 1
            await gate.wait()
        }
    }

    func release() async { await gate.release() }
}

/// Real-time bounds are proved by scripts/timing.sh, where nothing shares the processor.
enum QuietRun { static let isOn = ProcessInfo.processInfo.environment["BEDFORD_QUIET_RUN"] != nil }
