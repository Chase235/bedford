import FairPlay
import Foundation
import Rules
import Synchronization

/// How a game is played back. Real time scales recorded think times, and a beat spends the same time on every move.
public enum Pace: Sendable, Hashable {
    case realTime(multiplier: Double)
    case beat(secondsPerMove: Double)
}

/// One step of playback.
public struct PlayerStep: Sendable, Hashable {
    public var ply: Int
    public var move: RecordedMove
    public var position: Position
    public var whiteClock: Duration?
    public var blackClock: Duration?
}

/// What a step did. `refused` means the permit ended or the player was already at that end of the game.
public enum StepOutcome: Sendable, Hashable {
    case moved(PlayerStep)
    case atStart
    case refused
}

/// Why playing stopped.
public enum PlayerStop: Sendable, Hashable {
    case finished
    case paused
    case cancelled
    case permitEnded
}

/// A source of time the player schedules against. Tests inject their own.
public protocol PlaybackClock: Sendable {
    /// Time since an origin of the clock's choosing. It never goes back.
    func now() -> Duration
    func sleep(until deadline: Duration) async throws
}

public struct SystemPlaybackClock: PlaybackClock {
    private let clock = ContinuousClock()
    private let origin: ContinuousClock.Instant

    public init() {
        origin = clock.now
    }

    public func now() -> Duration {
        origin.duration(to: clock.now)
    }

    public func sleep(until deadline: Duration) async throws {
        try await clock.sleep(until: origin.advanced(by: deadline))
    }
}

/// Walks a game forward and back and, when playing, yields each next move after the right delay.
public actor PGNPlayer {
    public nonisolated let record: GameRecord
    public private(set) var ply = 0
    /// Set when playing ends, and cleared when it starts. Nil while playing.
    public private(set) var stopReason: PlayerStop?

    /// The delay used where a clock is missing and a real-time pace has no beat of its own.
    public static let defaultBeat: Duration = .seconds(2)
    private let permit: ViewingPermit
    private let lock: FairPlayLock
    private let clock: any PlaybackClock
    private let whiteClocks: [Duration?]
    private let blackClocks: [Duration?]
    private var runner: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var continuation: AsyncStream<PlayerStep>.Continuation?
    private var generation = 0

    /// `lock` is the one that issued `permit`. The player listens to it while playing, so it reacts the moment the
    /// permit ends and sleeps otherwise.
    public init(permit: ViewingPermit, lock: FairPlayLock) {
        self.init(permit: permit, lock: lock, clock: SystemPlaybackClock())
    }

    init(permit: ViewingPermit, lock: FairPlayLock, clock: any PlaybackClock) {
        self.permit = permit
        self.lock = lock
        self.clock = clock
        self.record = permit.record
        var white: [Duration?] = [nil], black: [Duration?] = [nil]
        for (index, recorded) in permit.record.moves.enumerated() {
            let mover = permit.record.positions[index].sideToMove
            white.append(mover == .white ? recorded.clock ?? white[index] : white[index])
            black.append(mover == .black ? recorded.clock ?? black[index] : black[index])
        }
        whiteClocks = white
        blackClocks = black
    }

    /// False once the permit has ended. A closed player shows no game: `moveCount` is 0, `position` is the start
    /// and `current` is nil.
    public nonisolated var isOpen: Bool { permit.isValid }

    public var moveCount: Int { checkOpen() ? record.moves.count : 0 }
    public var position: Position { checkOpen() ? record.positions[ply] : .start }
    public var isPlaying: Bool { runner != nil }

    /// The step the player stands on, or nil at the start or when the permit has ended.
    public var current: PlayerStep? { checkOpen() ? step(at: ply) : nil }

    @discardableResult
    public func forward() -> PlayerStep? {
        guard moveIfAllowed(to: ply + 1) else { return nil }
        return step(at: ply)
    }

    /// Nil when the move left the player at the start or was refused. `move(toPly:)` tells those apart.
    @discardableResult
    public func back() -> PlayerStep? {
        guard moveIfAllowed(to: ply - 1) else { return nil }
        return step(at: ply)
    }

    @discardableResult
    public func seek(toPly target: Int) -> PlayerStep? {
        guard moveIfAllowed(to: target) else { return nil }
        return step(at: ply)
    }

    /// Seeks like `seek`, clamped to the game, and says what happened.
    @discardableResult
    public func move(toPly target: Int) -> StepOutcome {
        guard moveIfAllowed(to: target) else { return .refused }
        return step(at: ply).map(StepOutcome.moved) ?? .atStart
    }

    public func pause() {
        stop(.paused)
    }

    /// Plays from the current ply to the last move. The stream ends when the game does, when `pause` is called,
    /// when the caller stops reading it, or when the permit ends. `stopReason` says which.
    public func play(pace: Pace) -> AsyncStream<PlayerStep> {
        stop(.cancelled)
        let (stream, continuation) = AsyncStream.makeStream(of: PlayerStep.self, bufferingPolicy: .unbounded)
        stopReason = nil
        guard permit.isValid else {
            stopReason = .permitEnded
            continuation.finish()
            return stream
        }
        guard ply < record.moves.count else {
            stopReason = .finished
            continuation.finish()
            return stream
        }
        generation += 1
        let id = generation
        self.continuation = continuation
        let delays = Self.delays(for: record, pace: pace)
        let start = clock.now()
        let task = Task { await self.run(delays: delays, start: start, id: id) }
        runner = task
        let deadline = permit.timeToDeadline.map { start + $0 }
        watcher = Task { await self.watch(id: id, deadline: deadline) }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Think time for each move from the clocks alone, borrowing `beat` where a clock is missing. An increment can begin partway through.
    ///
    /// A move's time is the same side's previous clock less its own. A rise means time was added and the
    /// clocks alone cannot say how long the move took, so it borrows the beat, like a missing clock or a first move.
    static func thinkTimes(for record: GameRecord, beat: Duration) -> [Duration] {
        record.moves.indices.map { index in
            guard index >= 2, let before = record.moves[index - 2].clock, let after = record.moves[index].clock,
                  before >= after else { return beat }
            return before - after
        }
    }

    /// The wait before each move at `pace`.
    static func delays(for record: GameRecord, pace: Pace) -> [Duration] {
        switch pace {
        case .realTime(let multiplier):
            let divisor = multiplier.isNaN ? 1 : min(max(multiplier, speedRange.lowerBound), speedRange.upperBound)
            return thinkTimes(for: record, beat: defaultBeat).map { min($0 / divisor, longestWait) }
        case .beat(let seconds):
            let clamped = seconds.isNaN ? 2 : min(max(seconds, beatRange.lowerBound), beatRange.upperBound)
            return Array(repeating: .seconds(clamped), count: record.moves.count)
        }
    }

    /// The speeds and beats the speed control offers. A pace outside them is clamped.
    static let speedRange: ClosedRange<Double> = 1...256
    static let beatRange: ClosedRange<Double> = 0.125...8
    static let longestWait: Duration = .seconds(86_400)

    private func checkOpen() -> Bool {
        if permit.isValid { return true }
        if runner != nil { stop(.permitEnded) } else { stopReason = .permitEnded }
        return false
    }

    private func moveIfAllowed(to target: Int) -> Bool {
        stop(.paused)
        guard checkOpen() else { return false }
        let clamped = min(max(target, 0), record.moves.count)
        if clamped == ply && target != clamped { return false }
        ply = clamped
        return true
    }

    private func step(at index: Int) -> PlayerStep? {
        guard index > 0 else { return nil }
        return PlayerStep(
            ply: index, move: record.moves[index - 1], position: record.positions[index],
            whiteClock: whiteClocks[index], blackClock: blackClocks[index]
        )
    }

    private func stop(_ reason: PlayerStop) {
        guard let runner else { return }
        generation += 1
        runner.cancel()
        self.runner = nil
        watcher?.cancel()
        watcher = nil
        stopReason = reason
        continuation?.finish()
        continuation = nil
    }

    private func run(delays: [Duration], start: Duration, id: Int) async {
        var target = Duration.zero
        while id == generation, ply < record.moves.count {
            target = min(target + delays[ply], Self.longestWait * record.moves.count)
            do {
                try await clock.sleep(until: start + target)
            } catch {
                return end(.cancelled, id: id)
            }
            guard id == generation else { return }
            guard permit.isValid else { return end(.permitEnded, id: id) }
            ply += 1
            if let step = step(at: ply) { continuation?.yield(step) }
        }
        end(.finished, id: id)
    }

    /// Ends playing when the lock reports a change that took the permit, or when its age limit passes. The
    /// subscription is made before the permit is read again, so a change in between is not missed.
    private func watch(id: Int, deadline: Duration?) async {
        let changes = await lock.changes()
        let permit = self.permit, clock = self.clock
        let ended = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                if !permit.isValid { return true }
                for await _ in changes where !permit.isValid { return true }
                return false
            }
            if let deadline {
                group.addTask {
                    do { try await clock.sleep(until: deadline) } catch { return false }
                    return !permit.isValid
                }
            }
            for await ended in group where ended {
                group.cancelAll()
                return true
            }
            return false
        }
        if ended { permitEnded(id: id) }
    }

    private func permitEnded(id: Int) {
        guard id == generation else { return }
        stop(.permitEnded)
    }

    private func end(_ reason: PlayerStop, id: Int) {
        guard id == generation else { return }
        generation += 1
        watcher?.cancel()
        watcher = nil
        runner = nil
        stopReason = reason
        continuation?.finish()
        continuation = nil
    }
}

/// A library game. Its tags are read when the library loads. Its moves are parsed and replayed on first use,
/// so loading the list does not pay for the games nobody opens.
public struct WatchGame: Sendable, Hashable, Identifiable {
    private final class Source: Sendable {
        let text: String?
        private let parsed: Mutex<GameRecord?>

        init(text: String?, parsed: GameRecord?) {
            self.text = text
            self.parsed = Mutex(parsed)
        }

        var isParsed: Bool { parsed.withLock { $0 != nil } }

        func record() throws -> GameRecord {
            try parsed.withLock { held in
                if let held { return held }
                guard let text, let first = try PGN.parse(text).first else { throw PGNError.parse("no game") }
                held = first
                return first
            }
        }
    }

    public let id: String
    public let tags: [String: String]
    public let hasClocks: Bool
    private let source: Source

    public init(id: String, record: GameRecord) {
        self.id = id
        tags = record.tags
        hasClocks = record.moves.contains { $0.clock != nil }
        source = Source(text: nil, parsed: record)
    }

    init(id: String, text: String, tags: [String: String]) {
        self.id = id
        self.tags = tags
        hasClocks = text.contains("[%clk")
        source = Source(text: text, parsed: nil)
    }

    /// The game with every move replayed. The first call parses and later calls share the result. A game that is
    /// not legal gives an empty game with the same tags here, and `loadRecord` is the call that says why.
    public var record: GameRecord {
        (try? source.record()) ?? (try! GameRecord(tags: tags, start: .start, moves: []))
    }

    public func loadRecord() throws -> GameRecord {
        try source.record()
    }

    var isParsed: Bool { source.isParsed }

    public static func == (a: WatchGame, b: WatchGame) -> Bool {
        a.id == b.id && a.tags == b.tags && a.hasClocks == b.hasClocks
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

public enum LibraryError: Error, Sendable, Hashable {
    case missing
    case unreadable(file: String)
}

/// The bundled famous games.
public struct WatchLibrary: Sendable {
    public let games: [WatchGame]

    public init(games: [WatchGame]) {
        self.games = games
    }

    static var folder: URL? { Bundle.module.url(forResource: "Library", withExtension: nil) }

    public static func bundled() throws -> WatchLibrary {
        guard let folder else { throw LibraryError.missing }
        return try load(from: folder)
    }

    /// Reads the library on a background thread, so the launch path never reads files on the main thread.
    public static func bundledOffMain() async throws -> WatchLibrary {
        if let held = shared.withLock({ $0 }) { return held }
        guard let folder else { throw LibraryError.missing }
        let loaded = try await loadOffMain(from: folder)
        return shared.withLock { held in
            if let held { return held }
            held = loaded
            return loaded
        }
    }

    /// The bundled games never change in a run and a game replays its moves once, so every caller shares one set.
    private static let shared = Mutex<WatchLibrary?>(nil)

    static func loadOffMain(from folder: URL) async throws -> WatchLibrary {
        try await Task.detached { try load(from: folder) }.value
    }

    /// Reads the tags of every `.pgn` file in `folder` in name order. The file name without its extension is the
    /// game's id. A file that cannot be read or holds no tags fails the load. The moves wait for first use.
    public static func load(from folder: URL) throws -> WatchLibrary {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "pgn" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let games = try files.map { file -> WatchGame in
            let id = file.deletingPathExtension().lastPathComponent
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                throw LibraryError.unreadable(file: file.lastPathComponent)
            }
            let tags = PGNTags.read(text)
            guard !tags.isEmpty else { throw LibraryError.unreadable(file: file.lastPathComponent) }
            return WatchGame(id: id, text: text, tags: tags)
        }
        return WatchLibrary(games: games)
    }
}

/// The tag pairs at the head of a PGN game, read without touching the moves.
enum PGNTags {
    static func read(_ text: String) -> [String: String] {
        var tags: [String: String] = [:]
        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return }
            guard trimmed.hasPrefix("["), trimmed.hasSuffix("]"),
                  let open = trimmed.firstIndex(of: "\""), let close = trimmed.lastIndex(of: "\""), open < close
            else {
                stop = true
                return
            }
            let name = trimmed.dropFirst().prefix { !$0.isWhitespace }
            var value = ""
            var escaped = false
            for character in trimmed[trimmed.index(after: open)..<close] {
                if escaped {
                    value.append(character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else {
                    value.append(character)
                }
            }
            tags[String(name)] = value
        }
        return tags
    }
}

public enum EvaluationSource: Sendable, Hashable {
    case cloud, engine
}

/// A score from White's side.
public enum Score: Sendable, Hashable {
    case centipawns(Int)
    /// Moves to mate. Positive when White mates.
    case mate(Int)
}

public struct EvaluationLine: Sendable, Hashable {
    public var moves: [Move]
    public var score: Score

    public init(moves: [Move], score: Score) {
        self.moves = moves
        self.score = score
    }
}

public struct Evaluation: Sendable, Hashable {
    public var score: Score
    public var depth: Int
    public var lines: [EvaluationLine]
    public var source: EvaluationSource

    public init(score: Score, depth: Int, lines: [EvaluationLine], source: EvaluationSource) {
        self.score = score
        self.depth = depth
        self.lines = lines
        self.source = source
    }
}

/// Why an evaluation did not happen.
public enum EvaluationError: Error, Sendable, Hashable {
    /// The permit stopped being valid before or during the work.
    case permitEnded
    case positionRefused
    case cloudStatus(Int)
    case cloudUnreadable
    case engineLaunchFailed
    case engineExited
    case engineTimedOut
}
