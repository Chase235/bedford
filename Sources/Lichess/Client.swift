import Foundation

public enum ColorChoice: String, Sendable, Hashable { case white, black, random }

/// The clock of a game to be made. Lichess takes the limit in seconds for challenges and in minutes for seeks.
public enum TimeSpec: Sendable, Hashable {
    case realTime(limitSeconds: Int, incrementSeconds: Int)
    case correspondence(days: Int)
    case unlimited
}

public struct ChallengeRequest: Sendable, Hashable {
    public var time: TimeSpec
    public var rated: Bool
    public var color: ColorChoice

    public init(time: TimeSpec, rated: Bool = false, color: ColorChoice = .random) {
        self.time = time
        self.rated = rated
        self.color = color
    }
}

public enum DeclineReason: String, Sendable, Hashable {
    case generic, later, tooFast, tooSlow, timeControl, rated, casual, standard, variant, noBot, onlyBot
}

/// A real-time seek, held open outside the queue. It finishes when someone joins, and cancelling the consumer withdraws the seek.
public typealias SeekStream = AsyncThrowingStream<Void, Error>

/// A playing list with the moment it was read, so a caller can show its age or call it unknown.
public struct PlayingSnapshot: Sendable, Hashable {
    public let list: PlayingList
    /// Time since the client was made, on the client's clock. Compare with `LichessClient.age(of:)`.
    public let readAt: Duration
}

/// Which event stream owns the one slot. A ticket keeps a late release from freeing a newer stream's claim.
final class EventSlot: Sendable {
    private let state = Locked<(owner: UInt64?, next: UInt64)>((nil, 1))

    func claim() -> UInt64? {
        state.withValue { state in
            guard state.owner == nil else { return nil }
            defer { state.next += 1 }
            state.owner = state.next
            return state.next
        }
    }

    func release(_ ticket: UInt64) {
        state.withValue { if $0.owner == ticket { $0.owner = nil } }
    }

    func clear() { state.withValue { $0.owner = nil } }
    var isHeld: Bool { state.value.owner != nil }
}

public actor LichessClient {
    private let config: LichessConfig
    private let queue: RequestQueue
    private let transport: any Transport
    private let tokens: any TokenStore
    private let clock: any Clock<Duration>
    private let liveness: LivenessMonitor
    private let stopwatch: Stopwatch
    private let eventSlot = EventSlot()
    private var username: String?
    private var epoch = 0
    private var seekLedger = SeekLedger()
    private var streams: [UUID: OpenStream] = [:]

    /// A stream's task and the way to end its consumer with a reason, so a 401 reads as signed out, not a lost line.
    private struct OpenStream {
        let task: Task<Void, Never>
        let finish: @Sendable (Error?) -> Void
    }

    public init(
        config: LichessConfig, queue: RequestQueue, transport: any Transport, tokens: any TokenStore,
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.config = config
        self.queue = queue
        self.transport = transport
        self.tokens = tokens
        self.clock = clock
        stopwatch = Stopwatch(clock)
        liveness = LivenessMonitor(clock)
    }

    /// Correspondence seeks opened in this session, and the sentence to show before the sixth.
    /// Counts correspondence seeks opened and real-time seeks held open right now.
    public var seeksOpened: Int { seekLedger.total }
    public func seekNotice() -> String? { seekLedger.warning }
    public var isEventStreamOpen: Bool { eventSlot.isHeld }

    public func account() async throws -> Account {
        let account: Account = try decode(try await send("GET", "/api/account"))
        username = account.username
        return account
    }

    public func playing() async throws -> PlayingList {
        try await playingSnapshot().list
    }

    public func playingSnapshot() async throws -> PlayingSnapshot {
        let list: PlayingList = try decode(try await send("GET", "/api/account/playing", query: [("nb", "50")]))
        unreadableLines += list.unreadable
        return PlayingSnapshot(list: list, readAt: stopwatch.elapsed)
    }

    public func age(of snapshot: PlayingSnapshot) -> Duration { stopwatch.elapsed - snapshot.readAt }

    /// Finishes the code exchange through the queue, so it obeys one-at-a-time and the 429 hold. Saves the token and names the user.
    /// A `state` that is not the one Bedford sent is refused as unauthorized.
    public func completeSignIn(code: String, verifier: String, state: String, expectedState: String) async throws {
        guard state == expectedState else { throw LichessError.unauthorized }
        endSession()
        let request = PKCE.tokenRequest(config: config, code: code, verifier: verifier)
        let (data, response) = try await queue.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw LichessError.response(status: response.statusCode, body: data)
        }
        let token: TokenResponse = try decode(data)
        try await tokens.save(token.accessToken)
        _ = try await account()
    }

    /// Forgets the account: the name, the seek count, open streams and any request still waiting under the old session.
    public func signedOut() {
        endSession()
    }

    /// Forgets the account and deletes the token at once, then revokes it on the server in the background, so a
    /// 429 hold never keeps the token in the Keychain. The revoke waits its turn in the queue and may fail unseen.
    public func signOut() async throws {
        let token = try? await tokens.load()
        let revoke = token.flatMap { try? revokeRequest(token: $0) }
        endSession()
        defer {
            if let revoke { Task { [queue] in _ = try? await queue.send(revoke) } }
        }
        try await tokens.delete()
    }

    private func revokeRequest(token: String) throws -> URLRequest {
        var request = try makeRequest("DELETE", "/api/token")
        request.setValue(config.userAgent(username: username), forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func endSession(reason: Error? = nil) {
        username = nil
        epoch += 1
        seekLedger = SeekLedger()
        eventSlot.clear()
        let ending = streams.values
        streams = [:]
        for stream in ending {
            stream.finish(reason)
            stream.task.cancel()
        }
    }

    private func noteFailure(_ error: Error) {
        if let error = error as? LichessError, error == .unauthorized { endSession(reason: error) }
    }

    /// Reads the username from the last account call and throws notSignedIn before there is one.
    public func finishedGames(max: Int) async throws -> [FinishedGame] {
        guard let username else { throw LichessError.notSignedIn }
        let body = try await send(
            "GET", "/api/games/user/\(Form.escape(username))",
            query: [("finished", "true"), ("max", String(max))], accept: "application/x-ndjson"
        )
        let decoder = JSONDecoder()
        return body.split(separator: 0x0A).filter { !$0.allSatisfy { $0 == 0x20 || $0 == 0x0D } }.compactMap {
            // One game Bedford cannot read must not hide the others.
            guard let game = try? decoder.decode(FinishedGame.self, from: Data($0)) else {
                unreadableLines += 1
                return nil
            }
            return game
        }
    }

    /// One request of an archive sync, through the queue like every other read.
    public func archivePage(_ step: ArchiveStep) async throws -> [FinishedGame] {
        try await archivePageWithLines(step).games
    }

    /// The page and how many games Lichess sent, unreadable ones included, which the plan's `lines` takes.
    public func archivePageWithLines(_ step: ArchiveStep) async throws -> (games: [FinishedGame], lines: Int) {
        guard let username else { throw LichessError.notSignedIn }
        let page = FinishedGame.page(ndjson: try await send(
            step.method, step.path(username: Form.escape(username)), query: step.query, plain: step.body,
            accept: "application/x-ndjson"
        ))
        unreadableLines += page.unreadable
        return (page.games, page.games.count + page.unreadable)
    }

    public func events() -> AsyncThrowingStream<LichessEvent, Error> {
        guard let ticket = eventSlot.claim() else {
            return AsyncThrowingStream { $0.finish(throwing: LichessError.eventStreamAlreadyOpen) }
        }
        return decodedStream(LichessEvent.self, path: "/api/stream/event", ticket: ticket, needsFirstLine: false)
    }

    /// Every game stream opens with gameFull, so an unreadable first line ends it with `decoding` rather than waiting.
    public func gameEvents(id: String) -> AsyncThrowingStream<GameStreamEvent, Error> {
        decodedStream(GameStreamEvent.self, path: "/api/board/game/stream/\(Form.escape(id))", ticket: nil, needsFirstLine: true)
    }

    /// The event stream, reopened at once when it dies or ends and then after 1, 2, 4 seconds up to 30.
    public func eventsReopening() -> AsyncThrowingStream<LichessEvent, Error> {
        StreamLiveness.reopening(clock: clock) { await self.events() }
    }

    /// The game stream, reopened the same way after a death. A clean end after a finished status stays ended; one
    /// while the game is on, as when Lichess restarts, reopens a few times in a row before it is taken as lost.
    public func gameEventsReopening(id: String) -> AsyncThrowingStream<GameStreamEvent, Error> {
        StreamLiveness.reopening(
            clock: clock, cleanEnd: .reopenUnlessFinal(retries: Self.cleanEndRetries, isFinal: \.isFinal)
        ) { await self.gameEvents(id: id) }
    }

    static let cleanEndRetries = 3

    /// Sends a move. Castling goes as the king's two-square step.
    public func move(gameID: String, uci: String, offeringDraw: Bool = false) async throws {
        _ = try await send(
            "POST", "/api/board/game/\(Form.escape(gameID))/move/\(Form.escape(uci))",
            query: offeringDraw ? [("offeringDraw", "true")] : [], priority: .move
        )
    }

    public func seekCorrespondence(days: Int, rated: Bool, color: ColorChoice) async throws -> SeekReceipt {
        let receipt: SeekReceipt = try decode(try await send(
            "POST", "/api/board/seek",
            form: [("days", String(days)), ("rated", String(rated)), ("color", color.rawValue)]
        ))
        seekLedger.recordOpened()
        return receipt
    }

    /// Always sends the increment, because the server defaults it to 5.
    public func seekRealTime(minutes: Double, increment: Int, rated: Bool, color: ColorChoice) -> SeekStream {
        let (stream, continuation) = SeekStream.makeStream()
        let id = UUID()
        let time = minutes == minutes.rounded() ? String(Int(minutes)) : String(minutes)
        let task = Task {
            do {
                let (request, signer) = try await prepare(
                    "POST", "/api/board/seek",
                    form: [("time", time), ("increment", String(increment)), ("rated", String(rated)), ("color", color.rawValue)]
                )
                let held = try await queue.openStream(request, signer: signer)
                seekLedger.recordRealTimeOpened()
                defer { seekLedger.recordRealTimeClosed() }
                for try await _ in held {}
                continuation.finish()
            } catch {
                noteFailure(error)
                continuation.finish(throwing: error is CancellationError ? nil : error)
            }
            streams[id] = nil
        }
        streams[id] = OpenStream(task: task, finish: { continuation.finish(throwing: $0) })
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func challenge(user: String, _ request: ChallengeRequest) async throws -> Challenge {
        try decode(try await send(
            "POST", "/api/challenge/\(Form.escape(user))",
            form: Self.timeFields(request.time) + [("rated", String(request.rated)), ("color", request.color.rawValue)]
        ))
    }

    /// Starts a game against the Lichess AI and returns its id, which Lichess sends back with the new game.
    @discardableResult
    public func challengeAI(level: Int, _ request: ChallengeRequest) async throws -> String? {
        let body = try await send(
            "POST", "/api/challenge/ai",
            form: [("level", String(level))] + Self.timeFields(request.time) + [("color", request.color.rawValue)]
        )
        return (try? JSONDecoder().decode(AIGameReceipt.self, from: body))?.id
    }

    private struct AIGameReceipt: Decodable {
        let id: String
    }

    public func acceptChallenge(id: String) async throws {
        _ = try await send("POST", "/api/challenge/\(Form.escape(id))/accept")
    }

    public func declineChallenge(id: String, reason: DeclineReason = .generic) async throws {
        _ = try await send("POST", "/api/challenge/\(Form.escape(id))/decline", form: [("reason", reason.rawValue)])
    }

    /// `accept` true offers a draw or takes the opponent's offer, and false declines one.
    public func draw(gameID: String, accept: Bool) async throws {
        _ = try await send("POST", "/api/board/game/\(Form.escape(gameID))/draw/\(accept ? "yes" : "no")")
    }

    public func takeback(gameID: String, accept: Bool) async throws {
        _ = try await send("POST", "/api/board/game/\(Form.escape(gameID))/takeback/\(accept ? "yes" : "no")")
    }

    public func resign(gameID: String) async throws {
        _ = try await send("POST", "/api/board/game/\(Form.escape(gameID))/resign")
    }

    public func abort(gameID: String) async throws {
        _ = try await send("POST", "/api/board/game/\(Form.escape(gameID))/abort")
    }

    /// Ends the token on the server. Removing it from the Keychain stays with the caller.
    public func revokeToken() async throws {
        _ = try await send("DELETE", "/api/token")
    }

    /// For the reads kept in other files. They go through the queue like every other call.
    func read<T: Decodable>(_ path: String, query: [(String, String)] = []) async throws -> T {
        try decode(try await send("GET", path, query: query))
    }

    private static func timeFields(_ time: TimeSpec) -> [(String, String)] {
        switch time {
        case let .realTime(limit, increment): [("clock.limit", String(limit)), ("clock.increment", String(increment))]
        case let .correspondence(days): [("days", String(days))]
        case .unlimited: []
        }
    }

    /// Reads the token once, refusing at once when there is none, and hands it to the signer with the session it
    /// belongs to.
    private func prepare(
        _ method: String, _ path: String, query: [(String, String)] = [], form: [(String, String)]? = nil,
        plain: String? = nil, accept: String = "application/json"
    ) async throws -> (URLRequest, RequestQueue.Signer) {
        let epoch = epoch
        guard let token = try await tokens.load() else { throw LichessError.notSignedIn }
        let request = try makeRequest(method, path, query: query, form: form, plain: plain, accept: accept)
        return (request, signer(epoch: epoch, token: token))
    }

    private func makeRequest(
        _ method: String, _ path: String, query: [(String, String)] = [], form: [(String, String)]? = nil,
        plain: String? = nil, accept: String = "application/json"
    ) throws -> URLRequest {
        var text = config.baseURL.absoluteString + path
        if !query.isEmpty {
            text += "?" + query.map { "\(Form.escape($0.0))=\(Form.escape($0.1))" }.joined(separator: "&")
        }
        guard let url = URL(string: text) else { throw LichessError.transport("Bad address") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Form.encode(form)
        }
        if let plain {
            request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(plain.utf8)
        }
        return request
    }

    /// The session and name are checked when the request reaches the wire, so a request that waited out a hold never
    /// carries a token or name from a session that has ended. Every token change ends the session first.
    private func signer(epoch: Int, token: String) -> RequestQueue.Signer {
        { request in try await self.sign(request, epoch: epoch, token: token) }
    }

    private func sign(_ request: URLRequest, epoch: Int, token: String) throws -> URLRequest {
        guard epoch == self.epoch else { throw LichessError.notSignedIn }
        var request = request
        request.setValue(config.userAgent(username: username), forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func send(
        _ method: String, _ path: String, query: [(String, String)] = [], form: [(String, String)]? = nil,
        plain: String? = nil, accept: String = "application/json", priority: RequestQueue.Priority = .normal
    ) async throws -> Data {
        let (request, signer) = try await prepare(method, path, query: query, form: form, plain: plain, accept: accept)
        do {
            let (data, response) = try await queue.send(request, priority: priority, signer: signer)
            guard (200..<300).contains(response.statusCode) else {
                throw LichessError.response(status: response.statusCode, body: data)
            }
            return data
        } catch {
            noteFailure(error)
            throw error
        }
    }

    /// Lines and list items Lichess sent that Bedford could not read and passed over, since this client was made.
    public private(set) var unreadableLines = 0

    /// True while the one shared timer for the streams' silence limits is sleeping.
    public nonisolated var livenessTimerIsArmed: Bool { liveness.isArmed }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw LichessError.decoding("Lichess sent something Bedford could not read.")
        }
    }

    private func decodedStream<T: Decodable & Sendable>(
        _ type: T.Type, path: String, ticket: UInt64?, needsFirstLine: Bool
    ) -> AsyncThrowingStream<T, Error> {
        let (stream, continuation) = AsyncThrowingStream<T, Error>.makeStream()
        let id = UUID()
        let slot = eventSlot
        let task = Task {
            var failure: Error?
            do {
                let (request, signer) = try await prepare("GET", path, accept: "application/x-ndjson")
                let lines = StreamLiveness.watch(
                    try await queue.openStream(request, signer: signer), clock: clock, silenceLimit: StreamLiveness.silenceLimit, monitor: liveness,
                    passesKeepAlives: false
                )
                let decoder = JSONDecoder()
                var isFirst = true
                for try await line in lines where !line.allSatisfy(\.isWhitespace) {
                    // A line Bedford cannot read is passed over, so one of them never ends the stream.
                    guard let value = try? decoder.decode(T.self, from: Data(line.utf8)) else {
                        unreadableLines += 1
                        if isFirst, needsFirstLine {
                            throw LichessError.decoding("Lichess sent something Bedford could not read.")
                        }
                        continue
                    }
                    isFirst = false
                    continuation.yield(value)
                }
            } catch {
                failure = error is CancellationError ? nil : error
            }
            if let failure { noteFailure(failure) }
            if let ticket { slot.release(ticket) }
            streams[id] = nil
            continuation.finish(throwing: failure)
        }
        streams[id] = OpenStream(task: task, finish: { continuation.finish(throwing: $0) })
        continuation.onTermination = { _ in
            task.cancel()
            if let ticket { slot.release(ticket) }
        }
        return stream
    }
}
