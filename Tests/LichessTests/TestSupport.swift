import Foundation
import Lichess

enum Fixture {
    static func data(_ name: String) -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).json")
        return try! Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: data(name))
    }
}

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

    var now: Instant { lock.withLock { current } }
    var minimumResolution: Duration { .nanoseconds(1) }
    var sleeperCount: Int { lock.withLock { sleepers.count } }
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
            sleepers.removeAll { $0.deadline <= current }
            return due
        }
        due.sorted { $0.deadline < $1.deadline }.forEach { $0.continuation.resume() }
    }
}

func eventually(_ what: String = "condition", _ check: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<2000 {
        if await check() { return true }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return false
}

func settle() async {
    for _ in 0..<50 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(20))
}

struct Reply: Sendable {
    var status = 200
    var body = Data()
    var lines: [String] = []

    static func json(_ name: String, status: Int = 200) -> Reply { Reply(status: status, body: Fixture.data(name)) }
    static func text(_ text: String, status: Int = 200) -> Reply { Reply(status: status, body: Data(text.utf8)) }
    static let ok = Reply.text("{\"ok\":true}")
}

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value { lock.withLock { stored } }
    func withValue<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&stored) } }
}

actor FakeTransport: Transport {
    private(set) var requests: [URLRequest] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private var respond: @Sendable (URLRequest) -> Reply = { _ in .ok }
    private var gated = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []
    private var handles: [AsyncThrowingStream<String, Error>.Continuation] = []
    private var closed: Set<Int> = []

    func reply(_ respond: @escaping @Sendable (URLRequest) -> Reply) { self.respond = respond }

    func gate() { gated = true }

    func releaseOne() {
        if !gateWaiters.isEmpty { gateWaiters.removeFirst().resume() }
    }

    func releaseAll() {
        gated = false
        let all = gateWaiters
        gateWaiters = []
        all.forEach { $0.resume() }
    }

    var waitingAtGate: Int { gateWaiters.count }
    var openedStreams: Int { handles.count }
    private func markClosed(_ index: Int) { closed.insert(index) }
    func hasClosed(_ index: Int) -> Bool { closed.contains(index) }
    func handle(_ index: Int) -> AsyncThrowingStream<String, Error>.Continuation { handles[index] }

    var paths: [String] { requests.map { "\($0.httpMethod ?? "GET") \($0.url!.path)" } }

    private func enter(_ request: URLRequest) async {
        requests.append(request)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        if gated { await withCheckedContinuation { gateWaiters.append($0) } }
        inFlight -= 1
    }

    private func response(_ request: URLRequest, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await enter(request)
        let reply = respond(request)
        return (reply.body, response(request, reply.status))
    }

    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        await enter(request)
        let reply = respond(request)
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        if reply.status >= 300 {
            continuation.yield(String(decoding: reply.body, as: UTF8.self))
            continuation.finish()
        } else {
            reply.lines.forEach { continuation.yield($0) }
            let index = handles.count
            handles.append(continuation)
            continuation.onTermination = { [weak self] _ in Task { await self?.markClosed(index) } }
        }
        return (response(request, reply.status), stream)
    }
}

func formFields(_ request: URLRequest) -> [String: String] {
    let text = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    var fields: [String: String] = [:]
    for pair in text.split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        fields[String(parts[0]).removingPercentEncoding ?? ""] = String(parts[1]).removingPercentEncoding ?? ""
    }
    return fields
}

func makeClient(
    _ transport: any Transport, clock: TestClock = TestClock(), token: String? = "lip_secret", appVersion: String = "1.2",
    store: MemoryTokenStore? = nil
) -> (LichessClient, RequestQueue) {
    let queue = RequestQueue(transport: transport, clock: clock)
    let client = LichessClient(
        config: LichessConfig(appVersion: appVersion), queue: queue, transport: transport,
        tokens: store ?? MemoryTokenStore(token: token), clock: clock
    )
    return (client, queue)
}

/// Holds the token in memory only.
actor MemoryTokenStore: TokenStore {
    private var token: String?

    init(token: String? = nil) {
        self.token = token
    }

    func load() async throws -> String? { token }
    func save(_ token: String) async throws { self.token = token }
    func delete() async throws { token = nil }
}

/// Answers a path with a reply, and any path in `hanging` waits until its caller is cancelled, as URLSession does.
actor HangingTransport: Transport {
    private(set) var started: [String] = []
    private(set) var cancelled: [String] = []
    private let hanging: Set<String>

    init(hanging: Set<String>) { self.hanging = hanging }

    private func park(_ path: String) async throws {
        started.append(path)
        guard hanging.contains(path) else { return }
        let wake = Locked<CheckedContinuation<Void, Error>?>(nil)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) } else {
                    wake.withValue { $0 = continuation }
                }
            }
        } onCancel: {
            wake.withValue { $0 }?.resume(throwing: CancellationError())
            Task { await self.noteCancelled(path) }
        }
    }

    private func noteCancelled(_ path: String) { cancelled.append(path) }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await park(request.url!.path)
        return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        try await park(request.url!.path)
        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, AsyncThrowingStream { _ in })
    }
}

func get(_ path: String) -> URLRequest {
    URLRequest(url: URL(string: "https://lichess.org\(path)")!)
}
