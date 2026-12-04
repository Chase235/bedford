import FairPlay
import Foundation
import Rules
import Synchronization

let bothPolicies: [LockPolicy] = [.absolute, .position]
let allPolicies: [LockPolicy] = [.absolute, .position, .lichess]

func play(_ sans: [String], from start: Position = .start) -> Position {
    record(sans, from: start).positions.last!
}

func record(_ sans: [String], from start: Position = .start) -> GameRecord {
    var position = start
    var moves: [RecordedMove] = []
    for san in sans {
        guard let move = position.move(san: san), let next = position.applying(move) else {
            fatalError("illegal fixture move \(san)")
        }
        moves.append(RecordedMove(move: move, san: san))
        position = next
    }
    return try! GameRecord(tags: [:], start: start, moves: moves)
}

/// A one position record, as a library game that starts from a set-up position.
func setUp(_ position: Position) -> GameRecord {
    record([], from: position)
}

func game(_ id: String, at position: Position?, realTime: Bool = false) -> GameInProgress {
    GameInProgress(id: id, position: position, isRealTime: realTime)
}

func known(_ games: [GameInProgress]) -> Knowledge {
    .known(games: games, truncated: false)
}

func granted<T, E: Error>(_ result: Result<T, E>) -> Bool {
    if case .success = result { return true }
    return false
}

func refusal<T>(_ result: Result<T, Refusal>) -> Refusal? {
    if case .failure(let reason) = result { return reason }
    return nil
}

/// A source of instants the test moves by hand, for a lock whose permits age.
final class HandClock: Sendable {
    private let origin = ContinuousClock.now
    private let offset = Mutex<Duration>(.zero)

    var now: ContinuousClock.Instant { origin.advanced(by: offset.withLock { $0 }) }

    func advance(by amount: Duration) { offset.withLock { $0 += amount } }

    func lock(policy: LockPolicy) -> FairPlayLock {
        FairPlayLock(policy: policy, now: { [self] in now })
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

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var x = state
        x ^= x >> 33
        x = x &* 0xff51afd7ed558ccd
        x ^= x >> 33
        return x
    }
}

func randomPosition(_ random: inout SeededRandom, plies: Int) -> Position {
    var position = Position.start
    for _ in 0..<plies {
        guard let move = position.legalMoves().randomElement(using: &random),
              let next = position.applying(move) else { break }
        position = next
    }
    return position
}

/// Real-time bounds are proved by scripts/timing.sh, where nothing shares the processor.
enum QuietRun { static let isOn = ProcessInfo.processInfo.environment["BEDFORD_QUIET_RUN"] != nil }
