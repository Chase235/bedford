import FairPlay
import Foundation
import Game
import Lichess
import Review
import Rules

@testable import BedfordApp

/// A clock that moves only when a test says so.
final class TestClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    private struct Sleeper {
        let id: UInt64
        let deadline: Instant
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current = Instant(offset: .zero)
    private var sleepers: [Sleeper] = []
    private var nextID: UInt64 = 0
    private var resumes = 0

    /// How many sleeps this clock has ended, so a test can count the wakeups a stretch of time cost.
    var wakes: Int { lock.withLock { resumes } }
    var now: Instant { lock.withLock { current } }
    var minimumResolution: Duration { .nanoseconds(1) }
    var pendingDeadlines: [Duration] { lock.withLock { sleepers.map { $0.deadline.offset - current.offset } } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = lock.withLock { () -> UInt64 in nextID += 1; return nextID }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let ready = lock.withLock { () -> Bool in
                    if deadline <= current { return true }
                    sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return false
                }
                if ready { continuation.resume() }
            }
        } onCancel: {
            let gone = lock.withLock { () -> Sleeper? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: index)
            }
            gone?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by amount: Duration) {
        let due = lock.withLock { () -> [Sleeper] in
            current = current.advanced(by: amount)
            let due = sleepers.filter { $0.deadline <= current }
            resumes += due.count
            sleepers.removeAll { $0.deadline <= current }
            return due
        }
        due.sorted { $0.deadline < $1.deadline }.forEach { $0.continuation.resume() }
    }
}

func eventually(_ check: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<15000 {
        if await check() { return true }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return false
}

func settle() async {
    for _ in 0..<50 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(30))
}

/// The demo account with a clock a test moves.
@MainActor
struct Harness {
    let model: AppModel
    let transport: DemoTransport
    let lock: FairPlayLock
    let clock: TestClock
    let origin: ContinuousClock.Instant

    static func make(
        policy: LockPolicy = .absolute, populated: Bool = true, fillers: Int = 0, signedIn: Bool = true,
        signIn: (any SignInFlow)? = nil, isDemo: Bool = true, games: (any GameFactory)? = nil,
        settings: any SettingsStore = MemorySettings(), cloud: CloudEvaluator? = nil, files: any FileChooser = NoFileChooser(), defaults: UserDefaults? = nil
    ) -> Harness {
        let clock = TestClock()
        let origin = ContinuousClock.now
        let made = AppModel.makeDemo(
            timing: clock, clock: .following(clock, origin: origin), settings: settings, library: { stubLibrary() },
            games: games, policy: policy, populated: populated, fillers: fillers, signedIn: signedIn, signIn: signIn,
            isDemo: isDemo, cloud: cloud, files: files, defaults: defaults
        )
        return Harness(model: made.model, transport: made.transport, lock: made.lock, clock: clock, origin: origin)
    }

    /// The model's own now.
    var now: ContinuousClock.Instant { origin.advanced(by: clock.now.offset) }

    func reads() -> Int { transport.count(of: "GET /api/account/playing") }
}

func stubLibrary() -> WatchLibrary { stubbed }

/// Parsing is slow in a debug build and every harness asks, so the two games are read once.
private let stubbed: WatchLibrary = {
    let timed = """
    [Event "A match"]
    [White "Anderssen"]
    [Black "Kieseritzky"]
    [Date "1851.06.21"]
    [Result "1-0"]

    1. e4 { [%clk 0:30:00] } e5 { [%clk 0:30:00] } 2. Nf3 { [%clk 0:29:40] } Nc6 { [%clk 0:29:30] } 3. Bc4 { [%clk 0:29:00] } Bc5 { [%clk 0:29:10] } 1-0
    """
    let plain = """
    [Event "A casual game"]
    [White "Fischer"]
    [Black "Spassky"]
    [Date "1972.07.23"]
    [Result "1/2-1/2"]

    1. d4 d5 2. c4 e6 3. Nc3 Nf6 1/2-1/2
    """
    let games = [("a-timed", timed), ("b-plain", plain)].compactMap { id, text in
        (try? PGN.parse(text).first).map { WatchGame(id: id, record: $0) }
    }
    return WatchLibrary(games: games)
}()

func position(_ san: String, from start: Position = .start) -> Position {
    var position = start
    for text in san.split(separator: " ") {
        guard let move = position.move(san: String(text)), let next = position.applying(move) else {
            fatalError("illegal in a test: \(text)")
        }
        position = next
    }
    return position
}

/// A snapshot after `san`, with the player on `side`.
func snapshot(
    _ san: String, side: Side = .white, kind: Game.GameKind = .correspondence, sendState: Game.SendState = .none,
    placed: Move? = nil, result: GameResult? = nil, offers: PendingOffers = PendingOffers(), premove: Move? = nil,
    notice: String? = nil, abortable: Bool = false
) -> GameSnapshot {
    var positions = [Position.start]
    var moves: [Move] = []
    for text in san.split(separator: " ") {
        let move = positions.last!.move(san: String(text))!
        moves.append(move)
        positions.append(positions.last!.applying(move)!)
    }
    if let placed {
        moves.append(placed)
        positions.append(positions.last!.applying(placed)!)
    }
    return GameSnapshot(
        id: "t", kind: kind, positions: positions, moves: moves, playerSide: side,
        players: [.white: PlayerInfo(name: "Ada", rating: 1800), .black: PlayerInfo(name: "Ben", rating: 1700)],
        lastMove: moves.last, result: result, offers: offers, sendState: sendState, placedMove: placed,
        premove: premove, isAbortable: abortable, notice: notice
    )
}

func json<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(text.utf8))
}

/// A source that records when it is opened and closed, so a test can see the order.
final class Journal: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var entries: [String] { lock.withLock { lines } }
}

actor FakeSource: GameSource {
    nonisolated let snapshots: AsyncStream<GameSnapshot>
    private let continuation: AsyncStream<GameSnapshot>.Continuation
    private let name: String
    private let journal: Journal

    init(name: String, journal: Journal, snapshot: GameSnapshot) {
        self.name = name
        self.journal = journal
        (snapshots, continuation) = AsyncStream.makeStream()
        continuation.yield(snapshot)
        journal.add("open \(name)")
    }

    func place(_ move: Move) async throws {}
    func send() async throws {}
    func takeBack() async {}
    func askTakeback() async throws {}
    func premove(_ move: Move?) async {}
    func offerDraw() async throws {}
    func answerOffer(_ offer: OfferKind, accept: Bool) async throws {}
    func resign() async throws {}
    func abort() async throws {}

    func close() async {
        journal.add("close \(name)")
        continuation.finish()
    }
}

struct FakeFactory: GameFactory {
    let journal: Journal
    /// A pause inside opening, so two opens can overlap.
    var delay: Duration = .zero

    func live(id: String, side: Side, secondsLeft: Int?, readAt: ContinuousClock.Instant) async -> any GameSource {
        if delay > .zero { try? await Task.sleep(for: delay) }
        return FakeSource(name: id, journal: journal, snapshot: snapshot("e4 e5", side: side))
    }

    func local(start: Position, side: Side) async -> any GameSource {
        FakeSource(name: "local", journal: journal, snapshot: snapshot("", side: side, kind: .local))
    }
}

struct FakeSignIn: SignInFlow {
    var result: Result<SignInGrant, SignInError>

    func authorize(config: LichessConfig) async throws -> SignInGrant { try result.get() }
}

/// The real flow without the sheet: it waits on Lichess until a return link or Cancel arrives.
final class HeldSignIn: SignInFlow, @unchecked Sendable {
    static let state = "held"
    private let lock = NSLock()
    private var wait: SignInWait?

    private var started: [SignInStart] = []
    var starts: [SignInStart] { lock.withLock { started } }
    /// True once the wait exists, so a test can cancel or deliver without racing it.
    var isWaiting: Bool { lock.withLock { wait != nil } }

    func authorize(config: LichessConfig, start: SignInStart) async throws -> SignInGrant {
        lock.withLock { started.append(start) }
        return try await authorize(config: config)
    }

    func authorize(config: LichessConfig) async throws -> SignInGrant {
        let link: URL = try await withCheckedThrowingContinuation { continuation in
            lock.withLock { wait = SignInWait(state: Self.state, scheme: "app.bedford", resume: OneResume(continuation)) }
        }
        return try SignInGrant(link: link, verifier: "v", expectedState: Self.state)
    }

    func cancel() async { lock.withLock { wait }?.cancel() }
    func deliver(_ link: URL) async -> Bool { lock.withLock { wait }?.deliver(link) ?? false }
}

/// Real-time bounds are proved by scripts/timing.sh, where nothing shares the processor.
enum QuietRun { static let isOn = ProcessInfo.processInfo.environment["BEDFORD_QUIET_RUN"] != nil }
