import Foundation

extension LichessError {
    /// One reading of a failed response, for data calls and stream opens alike.
    static func response(status: Int, body: Data) -> LichessError {
        if status == 401 { return .unauthorized }
        return .http(status: status, message: serverMessage(body))
    }

    static func serverMessage(_ body: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            // The token endpoint puts a code such as invalid_grant in `error` and the sentence in `error_description`.
            if let text = object["error_description"] as? String, !text.isEmpty { return text }
            if let text = object["error"] as? String { return text }
            if let fields = object["error"] as? [String: Any] {
                let texts = fields.sorted { $0.key < $1.key }.flatMap { _, value -> [String] in
                    (value as? [String]) ?? (value as? String).map { [$0] } ?? []
                }
                if !texts.isEmpty { return texts.joined(separator: " ") }
            }
            if let text = object["error_description"] as? String { return text }
        }
        let text = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(300))
    }
}

/// Every request that is not a stream goes through here, one at a time. Rules are in spec/07 The request queue.
public actor RequestQueue {
    public enum Priority: Sendable { case normal, move }

    /// `until` is when the hold ends, as time since this queue was made on its own clock (see `elapsed`).
    public struct Hold: Sendable, Hashable {
        public let until: Duration
        public let wait: Duration
        public let reason: String
    }

    /// Adds what must be read at send time, after any wait, such as the token. Throwing refuses the request.
    public typealias Signer = @Sendable (URLRequest) async throws -> URLRequest

    public static let firstHold = Duration.seconds(60)
    public static let longestHold = Duration.seconds(600)

    private enum Delivery {
        case data(Data, HTTPURLResponse)
        case stream(AsyncThrowingStream<String, Error>)
    }

    private struct Waiter {
        let id: UInt64
        let request: URLRequest
        let priority: Priority
        let opensStream: Bool
        let signer: Signer?
        let continuation: CheckedContinuation<Delivery, Error>
    }

    private let transport: any Transport
    private let clock: any Clock<Duration>
    private let stopwatch: Stopwatch
    private var waiters: [Waiter] = []
    private var nextID: UInt64 = 0
    private var draining = false
    private var hold: Hold?
    private var consecutive429 = 0
    private var listeners: [UUID: AsyncStream<Hold?>.Continuation] = [:]

    private var running: Waiter?
    private var runningTask: Task<Void, Never>?
    private var slot: CheckedContinuation<Void, Never>?
    private var resolved: Set<UInt64> = []

    public init(transport: any Transport, clock: any Clock<Duration> = ContinuousClock()) {
        self.transport = transport
        self.clock = clock
        stopwatch = Stopwatch(clock)
    }

    /// Time since this queue was made, on the clock it sleeps on.
    public var elapsed: Duration { stopwatch.elapsed }

    public func send(
        _ request: URLRequest, priority: Priority = .normal, signer: Signer? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        guard case let .data(data, response) = try await enqueue(
            request, priority: priority, opensStream: false, signer: signer
        ) else {
            throw LichessError.transport("No response")
        }
        return (data, response)
    }

    public func openStream(_ request: URLRequest, signer: Signer? = nil) async throws -> AsyncThrowingStream<String, Error> {
        guard case let .stream(stream) = try await enqueue(request, priority: .normal, opensStream: true, signer: signer) else {
            throw LichessError.transport("No stream")
        }
        return stream
    }

    public var currentHold: Hold? { hold }

    public func holds() -> AsyncStream<Hold?> {
        let (stream, continuation) = AsyncStream<Hold?>.makeStream()
        let id = UUID()
        listeners[id] = continuation
        continuation.yield(hold)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeListener(id) }
        }
        return stream
    }

    private func removeListener(_ id: UUID) {
        listeners[id] = nil
    }

    private func publish(_ value: Hold?) {
        for continuation in listeners.values { continuation.yield(value) }
    }

    private func enqueue(
        _ request: URLRequest, priority: Priority, opensStream: Bool, signer: Signer?
    ) async throws -> Delivery {
        let id = nextID
        nextID += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(
                    id: id, request: request, priority: priority, opensStream: opensStream,
                    signer: signer, continuation: continuation
                ))
                if !draining {
                    draining = true
                    Task { await self.drain() }
                }
            }
        } onCancel: {
            Task { await self.withdraw(id) }
        }
    }

    /// A waiter still queued is dropped. One in flight is answered at once and its transport call is cancelled,
    /// so a seek whose headers never come cannot hold the slot against a move. The slot itself is freed only when
    /// that call has ended, in `execute`, so two requests are never on the wire together.
    private func withdraw(_ id: UInt64) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(throwing: CancellationError())
        } else if let current = running, current.id == id {
            runningTask?.cancel()
            resolve(current, .failure(CancellationError()))
        }
    }

    private func takeNext() -> Waiter? {
        let index = waiters.firstIndex { $0.priority == .move } ?? waiters.indices.first
        return index.map { waiters.remove(at: $0) }
    }

    private func drain() async {
        while true {
            if let current = hold {
                try? await clock.sleep(for: current.wait)
                hold = nil
                publish(nil)
                continue
            }
            guard let waiter = takeNext() else {
                draining = false
                return
            }
            await perform(waiter)
        }
    }

    private func perform(_ waiter: Waiter) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            slot = continuation
            running = waiter
            runningTask = Task { await self.execute(waiter) }
        }
    }

    private func release(_ id: UInt64) {
        guard running?.id == id else { return }
        running = nil
        runningTask = nil
        let freed = slot
        slot = nil
        freed?.resume()
    }

    private func resolve(_ waiter: Waiter, _ result: Result<Delivery, Error>) {
        guard running?.id == waiter.id, !resolved.contains(waiter.id) else { return }
        resolved.insert(waiter.id)
        waiter.continuation.resume(with: result)
    }

    private func execute(_ waiter: Waiter) async {
        defer { resolved.remove(waiter.id); release(waiter.id) }
        do {
            var request = waiter.request
            if let signer = waiter.signer { request = try await signer(request) }
            if waiter.opensStream {
                let (response, stream) = try await transport.lines(for: request)
                if response.statusCode == 429 { return refuse(waiter) }
                consecutive429 = 0
                if (200..<300).contains(response.statusCode) {
                    resolve(waiter, .success(.stream(stream)))
                } else {
                    var body = Data()
                    for try await line in stream { body.append(Data(line.utf8)); body.append(0x0A) }
                    resolve(waiter, .failure(LichessError.response(status: response.statusCode, body: body)))
                }
            } else {
                let (data, response) = try await transport.data(for: request)
                if response.statusCode == 429 { return refuse(waiter) }
                consecutive429 = 0
                resolve(waiter, .success(.data(data, response)))
            }
        } catch {
            resolve(waiter, .failure(error))
        }
    }

    private func refuse(_ waiter: Waiter) {
        let wait = min(Self.firstHold * (1 << min(consecutive429, 10)), Self.longestHold)
        consecutive429 += 1
        let current = Hold(until: stopwatch.elapsed + wait, wait: wait, reason: "Lichess asked Bedford to slow down. It tries again by itself.")
        hold = current
        publish(current)
        resolve(waiter, .failure(LichessError.rateLimited(retryAfter: wait)))
    }
}
