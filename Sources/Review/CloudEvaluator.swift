import FairPlay
import Foundation
import Rules
import Synchronization

/// The one request the cloud path makes. The app adapts its request queue to this.
public protocol CloudEvaluationTransport: Sendable {
    func get(_ url: URL) async throws -> (Data, HTTPURLResponse)
}

/// What the session remembers about positions already asked, kept only behind an evaluation permit.
final class EvaluationCache: Sendable {
    struct Key: Hashable {
        let position: PositionKey
        let lines: Int
    }

    private struct Entry {
        /// The permit that fetched the answer. Once it is invalid the standing set has changed, and the answer goes.
        let permit: EvaluationPermit
        let answer: Evaluation?
    }

    enum Lookup {
        case miss
        case hit(Evaluation?)
    }

    private let entries = Mutex<[Key: Entry]>([:])
    private let limit: Int

    init(limit: Int = 256) {
        self.limit = limit
    }

    var count: Int { entries.withLock { $0.count } }

    func read(_ permit: EvaluationPermit, lines: Int) -> Lookup {
        guard permit.isValid else { return .miss }
        let key = Key(position: permit.position.key, lines: lines)
        return entries.withLock { entries in
            guard let entry = entries[key] else { return .miss }
            guard entry.permit.isValid else {
                entries[key] = nil
                return .miss
            }
            return .hit(entry.answer)
        }
    }

    func store(_ answer: Evaluation?, for permit: EvaluationPermit, lines: Int) {
        guard permit.isValid else { return }
        let key = Key(position: permit.position.key, lines: lines)
        entries.withLock { entries in
            if entries[key] == nil, entries.count >= limit, let oldest = entries.keys.first { entries[oldest] = nil }
            entries[key] = Entry(permit: permit, answer: answer)
        }
    }

    func empty() {
        entries.withLock { $0.removeAll() }
    }
}

/// Requests in flight, so two callers asking for one position share one request.
final class Flights: Sendable {
    typealias Reply = (Data, Int)
    private let tasks = Mutex<[EvaluationCache.Key: Task<Reply, Error>]>([:])

    func join(_ key: EvaluationCache.Key, start: @escaping @Sendable () async throws -> Reply) -> Task<Reply, Error> {
        tasks.withLock { tasks in
            if let running = tasks[key] { return running }
            let task = Task { [self] in
                defer { remove(key) }
                return try await start()
            }
            tasks[key] = task
            return task
        }
    }

    private func remove(_ key: EvaluationCache.Key) {
        tasks.withLock { $0[key] = nil }
    }
}

/// Ends the cache follower when it is dropped or cancelled.
public final class CloudFollower: Sendable {
    private let task: Task<Void, Never>

    fileprivate init(_ task: Task<Void, Never>) {
        self.task = task
    }

    public func cancel() { task.cancel() }

    deinit { task.cancel() }
}

/// Asks the cloud about a position. Nil when the cloud has nothing, which is normal.
public struct CloudEvaluator: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> (Data, HTTPURLResponse)

    private let fetch: Fetch
    let cache = EvaluationCache()
    private let flights = Flights()

    public init(fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    public init(transport: some CloudEvaluationTransport) {
        self.init(fetch: { try await transport.get($0) })
    }

    /// The lock's standing set changing empties the cache at once. The follower is subscribed before this returns,
    /// and it ends when it is dropped, cancelled, or the lock ends.
    public func follow(_ lock: FairPlayLock) async -> CloudFollower {
        let cache = self.cache
        let changes = await lock.changes()
        return CloudFollower(Task {
            for await _ in changes { cache.empty() }
        })
    }

    /// Subscribes inside the task, so a change just after the call can be missed. Prefer `follow`.
    public func emptyOnChanges(of lock: FairPlayLock) -> Task<Void, Never> {
        let cache = self.cache
        return Task {
            for await _ in await lock.changes() { cache.empty() }
        }
    }

    public func evaluate(_ permit: EvaluationPermit, lines: Int = 1) async throws -> Evaluation? {
        guard permit.isValid else { throw EvaluationError.permitEnded }
        let count = min(max(lines, 1), 5)
        if case .hit(let answer) = cache.read(permit, lines: count) { return answer }
        let url = Self.url(for: permit.position, lines: count)
        let fetch = self.fetch
        let cache = self.cache
        let flight = flights.join(EvaluationCache.Key(position: permit.position.key, lines: count)) {
            let (data, response) = try await fetch(url)
            // Stored before the flight is forgotten, so a request that arrives as this one lands finds the answer and
            // sends nothing. A reply that cannot be read is each reader's to report.
            if permit.isValid, case .success(let answer) = Result(catching: {
                try Self.answer(data, status: response.statusCode, position: permit.position)
            }) {
                cache.store(answer, for: permit, lines: count)
            }
            return (data, response.statusCode)
        }
        let (data, status) = try await flight.value
        try Task.checkCancellation()
        guard permit.isValid else { throw EvaluationError.permitEnded }
        let answer = try Self.answer(data, status: status, position: permit.position)
        cache.store(answer, for: permit, lines: count)
        return answer
    }

    private static func answer(_ data: Data, status: Int, position: Position) throws -> Evaluation? {
        switch status {
        case 404: return nil
        case 200: return try read(data, position: position)
        default: throw EvaluationError.cloudStatus(status)
        }
    }

    static func url(for position: Position, lines: Int) -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "lichess.org"
        parts.path = "/api/cloud-eval"
        parts.queryItems = [URLQueryItem(name: "fen", value: position.fen), URLQueryItem(name: "multiPv", value: String(lines))]
        return parts.url!
    }

    private struct Wire: Decodable {
        struct Line: Decodable {
            let moves: String
            let cp: Int?
            let mate: Int?
        }

        let depth: Int
        let pvs: [Line]
    }

    static func read(_ data: Data, position: Position) throws -> Evaluation? {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw EvaluationError.cloudUnreadable }
        let lines = wire.pvs.compactMap { pv -> EvaluationLine? in
            let score: Score
            if let mate = pv.mate { score = .mate(mate) } else if let cp = pv.cp { score = .centipawns(cp) } else { return nil }
            var current = position
            var moves: [Move] = []
            for text in pv.moves.split(separator: " ") {
                guard let move = UCI.normalize(String(text), in: current), let next = current.applying(move) else { break }
                moves.append(move)
                current = next
            }
            return moves.isEmpty ? nil : EvaluationLine(moves: moves, score: score)
        }
        guard let first = lines.first else { return nil }
        return Evaluation(score: first.score, depth: wire.depth, lines: lines, source: .cloud)
    }
}
