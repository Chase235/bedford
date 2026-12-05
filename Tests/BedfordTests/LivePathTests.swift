import FairPlay
import Foundation
import Testing

@testable import BedfordApp
@testable import Lichess

/// Answers each path with a body a test gives, and holds streams open and silent.
private struct ScriptedTransport: Transport {
    var bodies: [String: (status: Int, body: String)]
    let asked = Asked()

    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        func add(_ path: String) { lock.withLock { paths.append(path) } }
        var all: [String] { lock.withLock { paths } }
    }

    private func response(_ request: URLRequest, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let path = request.url!.path
        asked.add(path)
        let reply = bodies[path] ?? (200, "")
        return (Data(reply.body.utf8), response(request, reply.status))
    }

    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        asked.add(request.url!.path)
        return (response(request, 200), AsyncThrowingStream { _ in })
    }
}

private struct RefusingStore: TokenStore {
    var onLoad: Int32?
    var onSave: Int32?

    func load() async throws -> String? {
        if let onLoad { throw KeychainError(status: onLoad) }
        return nil
    }
    func save(_ token: String) async throws { if let onSave { throw KeychainError(status: onSave) } }
    func delete() async throws {}
}

@MainActor
@Suite("The live path in the app")
struct AppLivePathTests {
    private static let account = #"{"id":"bobby","username":"Bobby","count":{"playing":2}}"#
    private static let game = #"{"gameId":"aaaaaaaa","fen":"rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1","color":"black","variant":{"key":"standard","name":"Standard"},"speed":"correspondence","isMyTurn":true,"opponent":{"id":"anna","username":"Anna","rating":1500}}"#
    private static let grant = SignInGrant(code: "c", verifier: "v", state: "s", expectedState: "s")

    private func model(
        _ transport: ScriptedTransport, tokens: any TokenStore, signIn: any SignInFlow = NoSignIn()
    ) -> AppModel {
        let queue = RequestQueue(transport: transport)
        let client = LichessClient(config: LichessConfig(), queue: queue, transport: transport, tokens: tokens)
        let services = AppServices(signIn: signIn, settings: MemorySettings(), library: { stubLibrary() })
        return AppModel(client: client, lock: FairPlayLock(policy: .absolute), services: services)
    }

    @Test("A list with one game Bedford cannot read shows the others, says so and keeps the lock shut")
    func unreadableGame() async {
        let transport = ScriptedTransport(bodies: [
            "/api/account": (200, Self.account),
            "/api/account/playing": (200, #"{"nbMyTurn":1,"nowPlaying":[\#(Self.game),{"gameId":"bbbbbbbb","color":"teal"}]}"#),
        ])
        let model = model(transport, tokens: MemoryTokenStore(token: "t"))
        await model.startSession()
        defer { model.eventsTask?.cancel() }
        #expect(model.session == .signedIn(name: "Bobby"))
        #expect(model.rows.map(\.id) == ["aaaaaaaa"])
        #expect(model.listStatus.unreadable == 1 && model.listStatus.failure == nil)
        #expect(model.notice == "Lichess listed a game Bedford could not read. Open it on lichess.org.")
        #expect(model.lastLockUpdate?.knowledge == .unknown("a game could not be read"))
        #expect(model.libraryRefusal != nil)
    }

    @Test("A list Bedford reads whole tells the lock the games, as before")
    func readableList() async {
        let transport = ScriptedTransport(bodies: [
            "/api/account": (200, Self.account),
            "/api/account/playing": (200, #"{"nbMyTurn":1,"nowPlaying":[\#(Self.game)]}"#),
        ])
        let model = model(transport, tokens: MemoryTokenStore(token: "t"))
        await model.startSession()
        defer { model.eventsTask?.cancel() }
        guard case .known(let games, false)? = model.lastLockUpdate?.knowledge else {
            Issue.record("the lock was told \(String(describing: model.lastLockUpdate?.knowledge))")
            return
        }
        #expect(games.map(\.id) == ["aaaaaaaa"])
        #expect(await eventually { transport.asked.all.contains("/api/stream/event") })
    }

    @Test("A Keychain that will not give the token at launch reads as signed out with the reason, and asks Lichess nothing")
    func keychainRefusesRead() async {
        let transport = ScriptedTransport(bodies: [:])
        let model = model(transport, tokens: RefusingStore(onLoad: -25308))
        await model.startSession()
        #expect(model.session == .signedOut(
            notice: "The Keychain is locked, so Bedford cannot reach your Lichess sign-in. Unlock it, then sign in again."))
        #expect(!model.isSignedIn && model.eventsTask == nil)
        #expect(model.lastLockUpdate?.knowledge == .unknown("the Keychain refused"))
        #expect(transport.asked.all.isEmpty)
    }

    @Test("A Keychain that will not save the token ends the sign-in signed out, with the reason in words")
    func keychainRefusesSave() async {
        let transport = ScriptedTransport(bodies: ["/api/token": (200, #"{"token_type":"Bearer","access_token":"lio_x"}"#)])
        let model = model(transport, tokens: RefusingStore(onSave: -25293), signIn: FakeSignIn(result: .success(Self.grant)))
        await model.startSession()
        await model.signIn()
        #expect(model.session == .signedOut(
            notice: "The Keychain refused Bedford (code -25293). Allow it when macOS asks, then sign in again."))
        #expect(transport.asked.all == ["/api/token"])
    }

    @Test("A refused code exchange, an unreadable answer and an account that will not read each end signed out with words")
    func exchangeFails() async {
        let cases: [(bodies: [String: (status: Int, body: String)], words: String)] = [
            (["/api/token": (400, #"{"error":"invalid_grant","error_description":"authorization code invalid, expired or consumed"}"#)],
             "Authorization code invalid, expired or consumed."),
            (["/api/token": (200, "<html>")], "Lichess sent something Bedford could not read. Try again."),
            (["/api/token": (503, "")], "Lichess refused that with status 503. Try again."),
            (["/api/token": (200, #"{"access_token":"lio_x"}"#), "/api/account": (200, "[]")],
             "Lichess sent something Bedford could not read. Try again."),
            (["/api/token": (200, #"{"access_token":"lio_x"}"#), "/api/account": (401, "")],
             "Your Lichess sign-in has ended. Sign in again."),
        ]
        for item in cases {
            let model = model(
                ScriptedTransport(bodies: item.bodies), tokens: MemoryTokenStore(), signIn: FakeSignIn(result: .success(Self.grant)))
            await model.startSession()
            await model.signIn()
            #expect(model.session == .signedOut(notice: item.words))
            #expect(!model.isSignedIn && model.eventsTask == nil)
        }
    }

    @Test("A first sign-in that works reads the account, the list and the finished games, then opens the event stream")
    func signInWorks() async {
        let transport = ScriptedTransport(bodies: [
            "/api/token": (200, #"{"token_type":"Bearer","access_token":"lio_x","expires_in":31536000}"#),
            "/api/account": (200, Self.account),
            "/api/account/playing": (200, #"{"nbMyTurn":1,"nowPlaying":[\#(Self.game)]}"#),
            "/api/games/user/Bobby": (200, "not json\n"),
        ])
        let store = MemoryTokenStore()
        let model = model(transport, tokens: store, signIn: FakeSignIn(result: .success(Self.grant)))
        await model.startSession()
        #expect(model.session == .signedOut(notice: nil))
        await model.signIn()
        defer { model.eventsTask?.cancel() }
        #expect(model.session == .signedIn(name: "Bobby"))
        #expect((try? await store.load()) == "lio_x")
        #expect(model.rows.map(\.id) == ["aaaaaaaa"])
        #expect(model.notice == nil)
        #expect(await eventually { transport.asked.all.contains("/api/stream/event") })
        #expect(Array(transport.asked.all.prefix(5)) == [
            "/api/token", "/api/account", "/api/account", "/api/account/playing", "/api/games/user/Bobby",
        ])
    }

    @Test("A sheet that fails to start and also calls back resumes once, and the first answer stands")
    func oneResume() async {
        let url = URL(string: "app.bedford://oauth?code=abc&state=xyz")!
        await #expect(throws: SignInError.failed("The sign-in sheet would not open.")) {
            _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, any Error>) in
                let resume = OneResume(continuation)
                let completion = WebSignIn.completion(resuming: resume)
                resume(.failure(SignInError.failed("The sign-in sheet would not open.")))
                completion(url, nil)
                DispatchQueue.global().async { completion(nil, nil) }
            }
        }
    }

    @Test("A time from the wire too large to count is written, not a stop")
    func hugeTimes() {
        #expect(!TimeText.realTime(.seconds(Int.max)).isEmpty)
        #expect(!TimeText.realTime(.milliseconds(Int.max)).isEmpty)
        #expect(!TimeText.correspondence(.seconds(Int.max)).isEmpty)
        #expect(TimeText.realTime(.seconds(-5)) == "0.0")
        let game = try? JSONDecoder().decode(NowPlayingGame.self, from: Data(
            (String(Self.game.dropLast()) + #","speed":"rapid","secondsLeft":9223372036854775807}"#).utf8))
        let row = game.map { ListedGame($0, readAt: .now).row() }
        #expect(row?.secondLine(at: .now).hasPrefix("your move · ") == true)
    }

    @Test("A 401 on the event stream ends the session in the app too, with the reason")
    func eventStreamUnauthorized() async {
        struct Expired: Transport {
            let inner: ScriptedTransport
            func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) { try await inner.data(for: request) }
            func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
                let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (response, AsyncThrowingStream { $0.finish() })
            }
        }
        let inner = ScriptedTransport(bodies: [
            "/api/account": (200, Self.account),
            "/api/account/playing": (200, #"{"nbMyTurn":1,"nowPlaying":[\#(Self.game)]}"#),
        ])
        let transport = Expired(inner: inner)
        let queue = RequestQueue(transport: transport)
        let store = MemoryTokenStore(token: "t")
        let client = LichessClient(config: LichessConfig(), queue: queue, transport: transport, tokens: store)
        let services = AppServices(signIn: NoSignIn(), settings: MemorySettings(), library: { stubLibrary() })
        let model = AppModel(client: client, lock: FairPlayLock(policy: .absolute), services: services)
        await model.startSession()
        #expect(await eventually { model.session == .signedOut(notice: "Your Lichess sign-in has ended. Sign in again.") })
        #expect(model.rows.isEmpty && model.eventsTask == nil)
        #expect((try? await store.load()) == nil)
        #expect(model.lastLockUpdate?.knowledge == .signedOut)
    }

    @Test("Each Keychain failure has a sentence that names the Keychain and says what to do")
    func keychainWords() {
        for status: Int32 in [-25308, -25293, -128, -25299, -34018] {
            let words = Words.failure(KeychainError(status: status))
            #expect(words.contains("Keychain") && words.contains("sign in again"))
            #expect(words != Words.failure(LichessError.transport("")))
        }
    }

    // A sign-in that waits on Lichess

    @Test("A sign-in left waiting on Lichess can be cancelled, and Sign in comes back")
    func cancelWaitingSignIn() async {
        let flow = HeldSignIn()
        let model = model(ScriptedTransport(bodies: [:]), tokens: MemoryTokenStore(), signIn: flow)
        await model.startSession()
        let signing = Task { await model.signIn() }
        #expect(await eventually { flow.isWaiting && model.session == .signingIn })
        await model.cancelSignIn()
        await signing.value
        #expect(model.session == .signedOut(notice: nil))
    }

    @Test("A Lichess return link that reaches the app outside the sheet finishes the sign-in")
    func returnLinkFinishesSignIn() async {
        let transport = ScriptedTransport(bodies: [
            "/api/token": (200, #"{"token_type":"Bearer","access_token":"lio_x","expires_in":31536000}"#),
            "/api/account": (200, Self.account),
            "/api/account/playing": (200, #"{"nbMyTurn":0,"nowPlaying":[]}"#),
            "/api/games/user/Bobby": (200, ""),
        ])
        let flow = HeldSignIn()
        let model = model(transport, tokens: MemoryTokenStore(), signIn: flow)
        await model.startSession()
        let signing = Task { await model.signIn() }
        #expect(await eventually { flow.isWaiting && model.session == .signingIn })
        #expect(await model.openSignInLink(URL(string: "app.bedford://oauth?code=c&state=\(HeldSignIn.state)")!))
        await signing.value
        defer { model.eventsTask?.cancel() }
        #expect(model.session == .signedIn(name: "Bobby"))
    }

    @Test("Create a free Lichess account starts the same sign-in on Lichess's sign-up form")
    func createAccountStart() async {
        let flow = HeldSignIn()
        let model = model(ScriptedTransport(bodies: [:]), tokens: MemoryTokenStore(), signIn: flow)
        await model.startSession()
        let signing = Task { await model.signIn(start: .createAccount) }
        #expect(await eventually { flow.isWaiting && model.session == .signingIn })
        #expect(flow.starts == [.createAccount])
        await model.cancelSignIn()
        await signing.value
    }

    @Test("A second press while Lichess is open never starts a second sign-in")
    func secondPressIgnored() async {
        let flow = HeldSignIn()
        let model = model(ScriptedTransport(bodies: [:]), tokens: MemoryTokenStore(), signIn: flow)
        await model.startSession()
        let signing = Task { await model.signIn() }
        #expect(await eventually { flow.isWaiting && model.session == .signingIn })
        await model.signIn(start: .createAccount)
        #expect(flow.starts == [.signIn])
        await model.cancelSignIn()
        await signing.value
    }

    @Test("A return link for another sign-in is refused, and the wait goes on")
    func strangerLinkRefused() async {
        let flow = HeldSignIn()
        let model = model(ScriptedTransport(bodies: [:]), tokens: MemoryTokenStore(), signIn: flow)
        await model.startSession()
        let signing = Task { await model.signIn() }
        #expect(await eventually { flow.isWaiting && model.session == .signingIn })
        #expect(!(await model.openSignInLink(URL(string: "app.bedford://oauth?code=c&state=other")!)))
        #expect(model.session == .signingIn)
        await model.cancelSignIn()
        await signing.value
    }

    @Test("A return link that arrives with no sign-in waiting says to sign in again")
    func lateLinkSaysSo() async {
        let model = model(ScriptedTransport(bodies: [:]), tokens: MemoryTokenStore(), signIn: HeldSignIn())
        await model.startSession()
        #expect(!(await model.openSignInLink(URL(string: "app.bedford://oauth?code=c&state=gone")!)))
        #expect(model.session == .signedOut(notice: Words.lateSignIn))
    }
}

@Suite("The wait for Lichess")
struct SignInWaitTests {
    @Test("Only a link on the app's scheme with this sign-in's state ends the wait")
    func onlyItsOwnLink() async throws {
        let link: URL = try await withCheckedThrowingContinuation { continuation in
            let wait = SignInWait(state: "s1", scheme: "app.bedford", resume: OneResume(continuation))
            #expect(!wait.deliver(URL(string: "app.bedford://oauth?code=c&state=s2")!))
            #expect(!wait.deliver(URL(string: "https://lichess.org/?code=c&state=s1")!))
            #expect(wait.deliver(URL(string: "app.bedford://oauth?code=c&state=s1")!))
            wait.cancel()
        }
        #expect(link.absoluteString == "app.bedford://oauth?code=c&state=s1")
    }

    @Test("Cancel ends the wait as closing the sheet does")
    func cancelEnds() async {
        await #expect(throws: SignInError.cancelled) {
            let _: URL = try await withCheckedThrowingContinuation { continuation in
                SignInWait(state: "s", scheme: "app.bedford", resume: OneResume(continuation)).cancel()
            }
        }
    }

    @Test("A return link becomes a grant, and Lichess's refusal becomes a cancel")
    func linkToGrant() throws {
        let grant = try SignInGrant(link: URL(string: "app.bedford://oauth?code=c&state=s")!, verifier: "v", expectedState: "s")
        #expect(grant == SignInGrant(code: "c", verifier: "v", state: "s", expectedState: "s"))
        #expect(throws: SignInError.cancelled) {
            try SignInGrant(link: URL(string: "app.bedford://oauth?error=access_denied&state=s")!, verifier: "v", expectedState: "s")
        }
    }
}
