import FairPlay
import Foundation
import Review
import Rules
import Synchronization

struct Fixture: Error {
    let note: String
    init(_ note: String) { self.note = note }
}

func emptyRecord() throws -> GameRecord {
    try GameRecord(tags: [:], start: .start, moves: [])
}

/// A lock that knows of no game, and a permit it issued for `position`.
func openLock(policy: LockPolicy = .lichess) async -> FairPlayLock {
    let lock = FairPlayLock(policy: policy)
    await lock.update(.known(games: [], truncated: false), at: .now)
    return lock
}

func evaluationPermit(
    _ lock: FairPlayLock, position: Position = .start
) async throws -> EvaluationPermit {
    switch await lock.evaluationPermit(for: position, in: try emptyRecord(), at: .now) {
    case .success(let permit): return permit
    case .failure(let refusal): throw Fixture("evaluation permit refused: \(refusal)")
    }
}

func viewingPermit(_ lock: FairPlayLock, record: GameRecord) async throws -> ViewingPermit {
    switch await lock.viewingPermit(for: record, at: .now) {
    case .success(let permit): return permit
    case .failure(let refusal): throw Fixture("viewing permit refused: \(refusal)")
    }
}

/// Puts a game on the board elsewhere, which changes the standing set and ends every permit issued before.
func startAnotherGame(_ lock: FairPlayLock, id: String = "elsewhere") async throws {
    guard let move = Move(uci: "e2e4"), let moved = Position.start.applying(move) else { throw Fixture("e2e4") }
    await lock.update(
        .known(games: [GameInProgress(id: id, position: moved, isRealTime: false)], truncated: false), at: .now
    )
}

/// Legal plies that never end: the knights step out and back.
func shuffleRecord(plies: Int, clocks: [Duration?] = [], tags: [String: String] = [:]) throws -> GameRecord {
    let cycle = ["g1f3", "g8f6", "f3g1", "f6g8"]
    let moves = (0..<plies).map { index in
        RecordedMove(
            move: Move(uci: cycle[index % 4])!, san: "x",
            clock: index < clocks.count ? clocks[index] : nil
        )
    }
    return try GameRecord(tags: tags, start: .start, moves: moves)
}

/// A clock the test moves by hand. Sleepers wake when time reaches them.
final class ManualClock: PlaybackClock {
    private struct Sleeper {
        let id: Int
        let deadline: Duration
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct State {
        var now: Duration = .zero
        var sleepers: [Sleeper] = []
        var next = 0
    }

    private let state = Mutex(State())

    func now() -> Duration { state.withLock { $0.now } }

    var sleeperCount: Int { state.withLock { $0.sleepers.count } }

    func sleep(until deadline: Duration) async throws {
        let id = state.withLock { state -> Int in
            state.next += 1
            return state.next
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let ready = state.withLock { state -> Bool in
                    if deadline <= state.now { return true }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return false
                }
                if ready { continuation.resume() }
            }
        } onCancel: {
            let gone = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return state.sleepers.remove(at: index)
            }
            gone?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by amount: Duration) {
        let due = state.withLock { state -> [Sleeper] in
            state.now += amount
            let due = state.sleepers.filter { $0.deadline <= state.now }
            state.sleepers.removeAll { $0.deadline <= state.now }
            return due
        }
        for sleeper in due { sleeper.continuation.resume() }
    }

    /// Waits until the player's runner and its permit watcher are both asleep, or the player has finished. The
    /// watcher sleeps to the permit's age limit, so a player with a limit holds two sleepers.
    func settle(player: PGNPlayer, sleepers: Int = 2) async {
        _ = await patiently {
            if sleeperCount >= sleepers { return true }
            return await !player.isPlaying
        }
    }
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

/// A source of instants the test moves by hand, for a lock whose permits age.
final class HandClock: Sendable {
    private let origin = ContinuousClock.now
    private let offset = Mutex<Duration>(.zero)

    var now: ContinuousClock.Instant { origin.advanced(by: offset.withLock { $0 }) }

    func advance(by amount: Duration) { offset.withLock { $0 += amount } }

    func lock(policy: LockPolicy = .lichess) -> FairPlayLock {
        FairPlayLock(policy: policy, now: { [self] in now })
    }
}

/// Counts what a fake cloud was asked.
final class CloudLog: Sendable {
    private let urls = Mutex<[URL]>([])
    var requests: [URL] { urls.withLock { $0 } }
    func note(_ url: URL) { urls.withLock { $0.append(url) } }
}

func response(_ url: URL, status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/2", headerFields: nil)!
}

func cloud(
    status: Int = 200, body: String, log: CloudLog = CloudLog(),
    before: (@Sendable () async -> Void)? = nil
) -> CloudEvaluator {
    CloudEvaluator { url in
        log.note(url)
        await before?()
        return (Data(body.utf8), response(url, status: status))
    }
}

/// A shell script that speaks just enough UCI to test the engine's plumbing, and logs what it is sent.
struct FakeEngine {
    let url: URL
    let log: URL

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fake-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("engine")
        log = folder.appendingPathComponent("received.txt")
        let script = """
        #!/bin/zsh
        zmodload zsh/system
        searching=0
        depth=0
        mpv=1
        pv="e2e4 e7e5"
        buf=''
        respond() {
          print -r -- "$1" >> '\(log.path)'
          case "$1" in
            uci) print "id name FakeFish"; print uciok;;
            isready) print readyok;;
            "setoption name MultiPV"*) mpv=${1##* };;
            "position fen"*) if [[ "$1" == *" b "* ]]; then pv="e7e5 g1f3"; else pv="e2e4 e7e5"; fi;;
            go*) searching=1; depth=0;;
            stop) if (( searching )); then print "bestmove e2e4"; searching=0; fi;;
            quit) exit 0;;
          esac
        }
        while true; do
          sysread -t 0.02 chunk
          rc=$?
          if (( rc == 5 )); then exit 0; fi
          if (( rc == 0 )); then
            buf+=$chunk
            while [[ $buf == *$'\\n'* ]]; do
              line=${buf%%$'\\n'*}
              buf=${buf#*$'\\n'}
              respond "$line"
            done
          fi
          if (( searching )); then
            depth=$((depth+1))
            for i in {1..$mpv}; do
              print "info depth $depth seldepth $depth multipv $i score cp $((26 - i)) nodes 1 nps 1 time 1 pv $pv"
            done
          fi
        done
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    var received: [String] {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

func isAlive(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0
}

/// Real-time bounds are proved by scripts/timing.sh, where nothing shares the processor.
enum QuietRun { static let isOn = ProcessInfo.processInfo.environment["BEDFORD_QUIET_RUN"] != nil }
