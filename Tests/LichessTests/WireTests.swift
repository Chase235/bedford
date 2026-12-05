import Foundation
import Lichess
import Testing

@Suite("PKCE")
struct PKCETests {
    @Test("The RFC 7636 appendix B vector gives the published challenge")
    func rfcVector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        #expect(PKCE.challenge(for: verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test("A verifier is 64 URL-safe characters, whatever the bytes")
    func verifierShape() {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        for bytes in [Array(UInt8(0)...UInt8(255)), [UInt8](repeating: 255, count: 64), [1, 2, 3]] {
            let verifier = PKCE.verifier(randomBytes: bytes)
            #expect(verifier.count == 64)
            #expect(verifier.allSatisfy { allowed.contains($0) })
        }
        #expect(PKCE.verifier(randomBytes: Array(0..<64)) == PKCE.verifier(randomBytes: Array(0..<64)))
        #expect(PKCE.randomVerifier() != PKCE.randomVerifier())
        #expect(PKCE.randomVerifier().count >= 43)
    }

    @Test("The authorize URL carries the client, redirect, scope, state and challenge")
    func authorizeURL() throws {
        let url = PKCE.authorizeURL(config: LichessConfig(), challenge: "abc", state: "xyz")
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.host == "lichess.org")
        #expect(parts.path == "/oauth")
        let items = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items == [
            "response_type": "code", "client_id": "bedford.board", "redirect_uri": "app.bedford://oauth",
            "scope": "board:play", "state": "xyz", "code_challenge_method": "S256", "code_challenge": "abc",
        ])
    }

    @Test("Create an account asks Lichess's authorize page for sign-up, which a signed-in browser skips")
    func signupURL() throws {
        let url = PKCE.authorizeURL(config: LichessConfig(), challenge: "abc", state: "xyz", signup: true)
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.path == "/oauth")
        #expect(parts.queryItems?.first { $0.name == "signup" }?.value == "true")
        #expect(parts.queryItems?.first { $0.name == "state" }?.value == "xyz")
        let plain = PKCE.authorizeURL(config: LichessConfig(), challenge: "abc", state: "xyz")
        #expect(URLComponents(url: plain, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "signup" } == false)
    }

    @Test("The token request is a form post with the verifier and no secret")
    func tokenRequest() {
        let request = PKCE.tokenRequest(config: LichessConfig(appVersion: "3"), code: "liu_x", verifier: "v")
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://lichess.org/api/token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Bedford/3")
        #expect(formFields(request) == [
            "grant_type": "authorization_code", "code": "liu_x", "code_verifier": "v",
            "redirect_uri": "app.bedford://oauth", "client_id": "bedford.board",
        ])
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("app.bedford%3A%2F%2Foauth"))
    }
}

@Suite("Line splitter")
struct LineSplitterTests {
    @Test("A blank keep-alive line comes out as an empty string")
    func keepAlive() {
        var splitter = LineSplitter()
        #expect(splitter.feed(Data("{\"a\":1}\n\n{\"b\":2}\n".utf8)) == ["{\"a\":1}", "", "{\"b\":2}"])
        #expect(splitter.finish() == nil)
    }

    @Test("A line split across chunks is joined, even inside a multi-byte character")
    func partialLines() {
        var splitter = LineSplitter()
        let bytes = Array("{\"n\":\"Zoë\"}\n\nnext\n".utf8)
        var out: [String] = []
        for byte in bytes { out += splitter.feed(Data([byte])) }
        #expect(out == ["{\"n\":\"Zoë\"}", "", "next"])
    }

    @Test("A final line with no newline is returned by finish")
    func finalLine() {
        var splitter = LineSplitter()
        #expect(splitter.feed(Data("one\ntwo".utf8)) == ["one"])
        #expect(splitter.finish() == "two")
        #expect(splitter.finish() == nil)
    }

    @Test("A carriage return before the newline is dropped")
    func crlf() {
        var splitter = LineSplitter()
        #expect(splitter.feed(Data("a\r\n\r\nb\r\n".utf8)) == ["a", "", "b"])
    }
}

@Suite("Stream liveness")
struct LivenessTests {
    private func run(_ clock: TestClock) -> (AsyncThrowingStream<String, Error>.Continuation, Task<[String], Error>) {
        let (source, handle) = AsyncThrowingStream<String, Error>.makeStream()
        let watched = StreamLiveness.watch(source, clock: clock)
        let reader = Task { () -> [String] in
            var seen: [String] = []
            for try await line in watched { seen.append(line) }
            return seen
        }
        return (handle, reader)
    }

    @Test("A stream silent for 14 seconds is alive")
    func alive() async {
        let clock = TestClock()
        let (handle, reader) = run(clock)
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(14))
        await settle()
        handle.yield("")
        handle.finish()
        #expect((try? await reader.value) == [""])
    }

    @Test("A stream silent for 16 seconds is dead and says so")
    func dead() async {
        let clock = TestClock()
        let (_, reader) = run(clock)
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(16))
        await #expect(throws: LichessError.streamDead) { try await reader.value }
    }

    @Test("Every line, a blank one too, starts the 15 seconds again")
    func lineResets() async {
        let clock = TestClock()
        let (handle, reader) = run(clock)
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(10))
        handle.yield("")
        await settle()
        clock.advance(by: .seconds(10))
        await settle()
        clock.advance(by: .seconds(4))
        await settle()
        handle.yield("late")
        handle.finish()
        #expect((try? await reader.value) == ["", "late"])
    }

    @Test("A stream the server closes ends cleanly, and an error passes through")
    func endings() async {
        let clock = TestClock()
        let (closed, one) = run(clock)
        closed.finish()
        #expect((try? await one.value) == [])
        let (failing, two) = run(clock)
        failing.finish(throwing: LichessError.transport("reset"))
        await #expect(throws: LichessError.transport("reset")) { try await two.value }
    }

    @Test("The reopen waits are 0, 1, 2, 4 up to 30, and a stream up for 60 seconds starts over")
    func schedule() {
        var schedule = ReopenSchedule()
        let waits = (0..<9).map { _ in schedule.delayAfterFailure(connectedFor: .seconds(2)) }
        #expect(waits == [0, 1, 2, 4, 8, 16, 30, 30, 30].map { Duration.seconds($0) })
        #expect(schedule.delayAfterFailure(connectedFor: .seconds(59)) == .seconds(30))
        #expect(schedule.delayAfterFailure(connectedFor: .seconds(60)) == .zero)
        #expect(schedule.delayAfterFailure(connectedFor: .seconds(1)) == .seconds(1))
    }

    @Test("A refusal that retrying cannot mend ends the reopening")
    func fatalEnds() async {
        let clock = TestClock()
        let stream: AsyncThrowingStream<String, Error> = StreamLiveness.reopening(clock: clock) {
            throw LichessError.unauthorized
        }
        await #expect(throws: LichessError.unauthorized) { for try await _ in stream {} }
    }
}

@Suite("URLSessionTransport")
struct TransportTests {
    final class Stub: URLProtocol, @unchecked Sendable {
        static let chunks = LockedBox<[String: [Data]]>([:])
        static let status = LockedBox<[String: Int]>([:])
        static let failing = LockedBox<Set<String>>([])
        static let hanging = LockedBox<Set<String>>([])
        static let stopped = LockedBox<Set<String>>([])

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {
            Stub.stopped.update { $0.insert(request.url!.path) }
        }

        override func startLoading() {
            let key = request.url!.path
            let code = Stub.status.value[key] ?? 200
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in Stub.chunks.value[key] ?? [] { client?.urlProtocol(self, didLoad: chunk) }
            if Stub.hanging.value.contains(key) { return }
            if Stub.failing.value.contains(key) {
                let target = self
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                    target.client?.urlProtocol(target, didFailWithError: URLError(.networkConnectionLost))
                }
                return
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func transport() -> URLSessionTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return URLSessionTransport(session: URLSession(configuration: configuration))
    }

    @Test("A data call returns the body and the status")
    func data() async throws {
        Stub.chunks.update { $0["/data"] = [Data("{\"ok\":true}".utf8)] }
        Stub.status.update { $0["/data"] = 400 }
        let (body, response) = try await transport().data(for: get("/data"))
        #expect(response.statusCode == 400)
        #expect(String(decoding: body, as: UTF8.self) == "{\"ok\":true}")
    }

    @Test("A stream delivers keep-alives, joins split lines and returns the last line without a newline")
    func lines() async throws {
        Stub.chunks.update {
            $0["/lines"] = [Data("{\"a\":".utf8), Data("1}\n\n".utf8), Data("\n{\"b\":2}\nlast".utf8)]
        }
        let (response, stream) = try await transport().lines(for: get("/lines"))
        #expect(response.statusCode == 200)
        var seen: [String] = []
        for try await line in stream { seen.append(line) }
        #expect(seen == ["{\"a\":1}", "", "", "{\"b\":2}", "last"])
    }

    @Test("A connection lost mid-stream ends the stream with a transport error after the lines already read")
    func midStreamError() async throws {
        Stub.chunks.update { $0["/broken"] = [Data("one\ntwo\n".utf8), Data(String(repeating: "x", count: 4096).utf8)] }
        Stub.failing.update { $0.insert("/broken") }
        let (_, stream) = try await transport().lines(for: get("/broken"))
        var seen: [String] = []
        do {
            for try await line in stream { seen.append(line) }
            Issue.record("the stream ended cleanly")
        } catch {
            #expect(error is LichessError)
        }
        #expect(seen == ["one", "two"])
    }

    @Test("Cancelling the reader closes the connection")
    func cancellationCloses() async throws {
        Stub.chunks.update { $0["/open"] = [Data("first\n".utf8), Data(String(repeating: "x", count: 4096).utf8)] }
        Stub.hanging.update { $0.insert("/open") }
        let wire = transport()
        let (_, stream) = try await wire.lines(for: get("/open"))
        let first = Locked<String?>(nil)
        let reader = Task {
            for try await line in stream where first.value == nil { first.withValue { $0 = line } }
        }
        #expect(await eventually { first.value == "first" })
        reader.cancel()
        _ = try? await reader.value
        #expect(await eventually { Stub.stopped.value.contains("/open") })
    }

    @Test("A stream open the server refuses returns the status and the body lines")
    func refusedOpen() async throws {
        Stub.chunks.update { $0["/refused"] = [Data("{\"error\":\"no\"}\n".utf8)] }
        Stub.status.update { $0["/refused"] = 500 }
        let (response, stream) = try await transport().lines(for: get("/refused"))
        #expect(response.statusCode == 500)
        var seen: [String] = []
        for try await line in stream { seen.append(line) }
        #expect(seen == ["{\"error\":\"no\"}"])
    }

    @Test("The default session keeps no cookies and no cache")
    func privateSession() {
        let configuration = URLSessionTransport.privateSession().configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.httpShouldSetCookies == false)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value { lock.withLock { stored } }
    func update(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

@Suite("Token stores")
struct TokenStoreTests {
    @Test("The memory store saves, reads and deletes")
    func memory() async throws {
        let store = MemoryTokenStore()
        #expect(try await store.load() == nil)
        try await store.save("lio_abc")
        #expect(try await store.load() == "lio_abc")
        try await store.delete()
        #expect(try await store.load() == nil)
    }

    @Test(
        "The real Keychain saves, reads and deletes a token under a throwaway service",
        .enabled(if: ProcessInfo.processInfo.environment["BEDFORD_KEYCHAIN_TESTS"] == "1")
    )
    func realKeychain() async throws {
        let store = KeychainTokenStore(service: "app.bedford.lichess.test.\(UUID().uuidString)", legacyService: nil)
        defer { Task { try? await store.delete() } }
        #expect(try await store.load() == nil)
        try await store.save("lio_one")
        try await store.save("lio_two")
        #expect(try await store.load() == "lio_two")
        try await store.delete()
        #expect(try await store.load() == nil)
    }

    private static let keychainOn = ProcessInfo.processInfo.environment["BEDFORD_KEYCHAIN_TESTS"] == "1"

    @Test("Two services in the real Keychain do not see each other's token", .enabled(if: keychainOn))
    func servicesAreSeparate() async throws {
        let one = KeychainTokenStore(service: "app.bedford.lichess.test.\(UUID().uuidString)", legacyService: nil)
        let two = KeychainTokenStore(service: "app.bedford.lichess.test.\(UUID().uuidString)", legacyService: nil)
        defer { Task { try? await one.delete(); try? await two.delete() } }
        try await one.save("lio_one")
        #expect(try await two.load() == nil)
        #expect(try await one.load() == "lio_one")
    }

    @Test("A token under the old service is moved to the new one on first read", .enabled(if: keychainOn))
    func legacyMigration() async throws {
        let old = "app.bedford.lichess.test.\(UUID().uuidString)"
        let legacy = KeychainTokenStore(service: old, legacyService: nil)
        let current = KeychainTokenStore(service: "app.bedford.lichess.test.\(UUID().uuidString)", legacyService: old)
        defer { Task { try? await legacy.delete(); try? await current.delete() } }
        try await legacy.save("lio_old")
        #expect(try await current.load() == "lio_old")
        #expect(try await legacy.load() == nil)
        #expect(try await current.load() == "lio_old")
    }
}
