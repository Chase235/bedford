import Foundation
import Lichess
import Testing

@Suite("New game limits")
struct NewGameRuleTests {
    @Test("The 8 minute rule counts each increment second as 40")
    func boundaries() {
        #expect(NewGameLimits.refusal(realTimeMinutes: 8, increment: 0) == nil)
        #expect(NewGameLimits.refusal(realTimeMinutes: 5, increment: 5) == nil)
        #expect(NewGameLimits.refusal(realTimeMinutes: 4, increment: 6) == nil)
        #expect(NewGameLimits.refusal(realTimeMinutes: 7, increment: 1)?.contains("8 minutes") == true)
        #expect(NewGameLimits.refusal(realTimeMinutes: 4, increment: 5)?.contains("8 minutes") == true)
        #expect(NewGameLimits.refusal(realTimeMinutes: 3, increment: 0)?.contains("8 minutes") == true)
        #expect(NewGameLimits.refusal(realTimeMinutes: 7.5, increment: 1) == nil)
        #expect(NewGameLimits.refusal(realTimeMinutes: 7.9, increment: 0) != nil)
    }

    @Test("With no games in progress there is nothing to say")
    func noGames() {
        #expect(NewGameLimits.refusal(gamesInProgress: 0) == nil)
    }
}

@Suite("Seek ledger")
struct SeekLedgerTests {
    @Test("A refused seek is not counted")
    func failedSeek() async {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{\"error\":\"no\"}", status: 400) }
        let (client, _) = makeClient(transport)
        for _ in 0..<6 { _ = try? await client.seekCorrespondence(days: 3, rated: false, color: .random) }
        #expect(await client.seeksOpened == 0)
        #expect(await client.seekNotice() == nil)
    }

    @Test("A real-time seek counts while it is held open, toward the five")
    func realTimeCounts() async throws {
        let transport = FakeTransport()
        await transport.reply { request in
            String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("days") ? .json("seek-receipt") : Reply(status: 200)
        }
        let (client, _) = makeClient(transport)
        for _ in 0..<4 { _ = try await client.seekCorrespondence(days: 3, rated: false, color: .random) }
        #expect(await client.seekNotice() == nil)

        await transport.reply { _ in Reply(status: 200) }
        let seek = await client.seekRealTime(minutes: 10, increment: 0, rated: false, color: .random)
        let reader = Task { for try await _ in seek {} }
        #expect(await eventually { await client.seeksOpened == 5 })
        #expect(await client.seekNotice()?.contains("five seeks") == true)

        reader.cancel()
        #expect(await eventually { await client.seeksOpened == 4 })
        #expect(await client.seekNotice() == nil)
    }
}

@Suite("Scope and host")
struct ScopeAndHostTests {
    @Test("The config is fixed to lichess.org and board:play")
    func fixed() {
        let config = LichessConfig(appVersion: "9")
        #expect(config.baseURL.absoluteString == "https://lichess.org")
        #expect(config.scope == "board:play")
        #expect(config.clientID == "bedford.board")
        #expect(config.redirectURI == "app.bedford://oauth")
    }

    @Test("No source file names the Bot API or a second scope")
    func sourceScan() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            scanned += 1
            for banned in ["bot:play", "/api/bot", "challenge:write", "\"http://"] {
                #expect(!text.contains(banned), "\(file.lastPathComponent) contains \(banned)")
            }
        }
        #expect(scanned > 10)
    }

    @Test("Every client method sends to lichess.org over https and never to a bot path")
    func everyRequest() async throws {
        let transport = FakeTransport()
        await transport.reply { request in
            switch request.url!.path {
            case "/api/account": .json("account")
            case "/api/account/playing": .json("playing-user")
            case "/api/board/seek": .json("seek-receipt")
            case "/api/token": .text("{\"access_token\":\"lio_x\"}")
            case let path where path.hasPrefix("/api/challenge/") && !path.hasSuffix("accept") && !path.hasSuffix("decline"):
                .json("challenge-created")
            case let path where path.hasPrefix("/api/games/user"): .text("")
            default: .ok
            }
        }
        let (client, _) = makeClient(transport)
        _ = try await client.account()
        _ = try await client.playing()
        _ = try await client.finishedGames(max: 5)
        try await client.move(gameID: "g", uci: "e2e4")
        _ = try await client.seekCorrespondence(days: 1, rated: false, color: .random)
        _ = try await client.challenge(user: "mary", ChallengeRequest(time: .unlimited))
        try await client.challengeAI(level: 1, ChallengeRequest(time: .unlimited))
        try await client.acceptChallenge(id: "c")
        try await client.declineChallenge(id: "c")
        try await client.draw(gameID: "g", accept: true)
        try await client.takeback(gameID: "g", accept: false)
        try await client.resign(gameID: "g")
        try await client.abort(gameID: "g")
        try await client.revokeToken()
        try await client.completeSignIn(code: "c", verifier: "v", state: "s", expectedState: "s")

        let seek = await client.seekRealTime(minutes: 10, increment: 0, rated: false, color: .random)
        let events = await client.events()
        let game = await client.gameEvents(id: "g")
        let readers = [Task { for try await _ in seek {} }, Task { for try await _ in events {} }, Task { for try await _ in game {} }]
        #expect(await eventually { await transport.requests.count >= 18 })
        readers.forEach { $0.cancel() }

        let requests = await transport.requests
        #expect(requests.count >= 18)
        for request in requests {
            #expect(request.url?.scheme == "https")
            #expect(request.url?.host == "lichess.org")
            #expect(request.url?.path.contains("/api/bot") == false)
        }
    }
}

@Suite("Token privacy")
struct TokenPrivacyTests {
    private let json = Data("{\"token_type\":\"Bearer\",\"access_token\":\"lio_SECRET123\",\"expires_in\":31536000}".utf8)

    @Test("A token response decodes with and without expires_in")
    func decodes() throws {
        let full = try JSONDecoder().decode(TokenResponse.self, from: json)
        #expect(full.accessToken == "lio_SECRET123")
        #expect(full.expiresIn == 31536000)
        let bare = try JSONDecoder().decode(TokenResponse.self, from: Data("{\"access_token\":\"lio_B\"}".utf8))
        #expect(bare.accessToken == "lio_B")
        #expect(bare.expiresIn == nil)
    }

    @Test("No way of printing a token response shows the token")
    func redacted() throws {
        let response = try JSONDecoder().decode(TokenResponse.self, from: json)
        var dumped = ""
        dump(response, to: &dumped)
        let texts = [String(describing: response), String(reflecting: response), "\(response)", dumped]
        for text in texts { #expect(!text.contains("SECRET123"), "\(text)") }
        #expect(Mirror(reflecting: response).children.isEmpty)
    }

    @Test("A failed request's error and a signed-out client show no token")
    func errorsAreClean() async {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{\"error\":\"Bad move\"}", status: 400) }
        let (client, _) = makeClient(transport)
        do { try await client.move(gameID: "g", uci: "e2e5") } catch {
            for text in [String(describing: error), String(reflecting: error), "\(error)"] {
                #expect(!text.contains("lip_secret"))
            }
        }
        let paths = await transport.paths
        #expect(paths.allSatisfy { !$0.contains("lip_secret") })
    }
}

@Suite("Sign-out")
struct SignOutTests {
    @Test("After sign-out and a second sign-in, the first user's name is gone")
    func nameDoesNotSurvive() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("account") }
        let store = MemoryTokenStore(token: "lip_one")
        let (client, _) = makeClient(transport, store: store)
        _ = try await client.account()
        try await client.signOut()
        #expect(try await store.load() == nil)
        #expect(await eventually { await transport.paths.last == "DELETE /api/token" })

        try await store.save("lip_two")
        await #expect(throws: LichessError.notSignedIn) { try await client.finishedGames(max: 5) }
        await transport.reply { _ in .ok }
        try await client.resign(gameID: "g")
        let request = try #require(await transport.requests.last)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Bedford/1.2")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_two")
    }

    @Test("The token is deleted even when the revoke fails")
    func revokeFails() async throws {
        let transport = FakeTransport()
        await transport.reply { $0.httpMethod == "DELETE" ? .text("{}", status: 500) : .json("account") }
        let store = MemoryTokenStore(token: "lip_one")
        let (client, _) = makeClient(transport, store: store)
        _ = try await client.account()
        try await client.signOut()
        #expect(try await store.load() == nil)
        await #expect(throws: LichessError.notSignedIn) { try await client.playing() }
    }

    @Test("Sign-out during a hold deletes the token at once and revokes it when the hold ends")
    func signOutDuringHold() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let store = MemoryTokenStore(token: "lip_one")
        let (client, _) = makeClient(transport, clock: clock, store: store)
        await transport.reply { _ in .text("{}", status: 429) }
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await client.playing() }
        await transport.reply { _ in Reply(status: 204) }
        try await client.signOut()
        #expect(try await store.load() == nil)
        #expect(await eventually { clock.sleeperCount == 1 })
        await settle()
        #expect(await transport.requests.count == 1)
        clock.advance(by: .seconds(60))
        #expect(await eventually { await transport.paths.last == "DELETE /api/token" })
        #expect(await transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer lip_one")
    }

    @Test("A 401 ends an open game stream as signed out, not as a lost connection")
    func unauthorizedEndsStreams() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in Reply(status: 200) }
        let (client, _) = makeClient(transport)
        let stream = await client.gameEventsReopening(id: "abcdefgh")
        let reader = Task { () -> Error? in
            do { for try await _ in stream {}; return nil } catch { return error }
        }
        #expect(await eventually { await transport.openedStreams == 1 })
        await transport.reply { _ in .text("{}", status: 401) }
        await #expect(throws: LichessError.unauthorized) { try await client.playing() }
        #expect(await reader.value as? LichessError == .unauthorized)
    }

    @Test("A 401 returns the client to signed out: the name is forgotten")
    func unauthorizedClears() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("account") }
        let (client, _) = makeClient(transport)
        _ = try await client.account()
        await transport.reply { _ in .text("{}", status: 401) }
        await #expect(throws: LichessError.unauthorized) { try await client.playing() }
        await #expect(throws: LichessError.notSignedIn) { try await client.finishedGames(max: 1) }
    }

    @Test("A request that waited out a hold does not go out under the session that ended")
    func queuedRequestDropped() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let store = MemoryTokenStore(token: "lip_old")
        let (client, _) = makeClient(transport, clock: clock, store: store)
        await transport.reply { _ in .text("{}", status: 429) }
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await client.playing() }

        await transport.reply { _ in .json("account") }
        let waiting = Task { try await client.account() }
        #expect(await eventually { clock.sleeperCount == 1 })
        await settle()
        await client.signedOut()
        try await store.save("lip_new")
        clock.advance(by: .seconds(60))
        await #expect(throws: LichessError.notSignedIn) { try await waiting.value }
        #expect(await transport.requests.count == 1)
    }

    @Test("Sign-in goes through the queue, checks state, saves the token and names the user")
    func completeSignIn() async throws {
        let transport = FakeTransport()
        await transport.reply { $0.url!.path == "/api/token" ? .text("{\"access_token\":\"lio_new\",\"token_type\":\"Bearer\"}") : .json("account") }
        let store = MemoryTokenStore()
        let (client, _) = makeClient(transport, token: nil, store: store)

        await #expect(throws: LichessError.unauthorized) {
            try await client.completeSignIn(code: "c", verifier: "v", state: "other", expectedState: "mine")
        }
        #expect(await transport.requests.isEmpty)

        try await client.completeSignIn(code: "c", verifier: "v", state: "mine", expectedState: "mine")
        #expect(try await store.load() == "lio_new")
        #expect(await transport.paths == ["POST /api/token", "GET /api/account"])
        #expect(await transport.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
        await transport.reply { _ in .ok }
        try await client.resign(gameID: "g")
        #expect(await transport.requests.last?.value(forHTTPHeaderField: "User-Agent") == "Bedford/1.2 (Bobby)")
    }

    @Test("A refused code exchange saves nothing")
    func refusedExchange() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{\"error\":\"invalid_grant\"}", status: 400) }
        let store = MemoryTokenStore()
        let (client, _) = makeClient(transport, token: nil, store: store)
        await #expect(throws: LichessError.http(status: 400, message: "invalid_grant")) {
            try await client.completeSignIn(code: "c", verifier: "v", state: "s", expectedState: "s")
        }
        #expect(try await store.load() == nil)
    }
}

@Suite("Playing list age")
struct PlayingAgeTests {
    @Test("A read carries the time it was made and ages with the clock")
    func snapshot() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        await transport.reply { _ in .json("playing-user") }
        let (client, _) = makeClient(transport, clock: clock)
        clock.advance(by: .seconds(10))
        let snapshot = try await client.playingSnapshot()
        #expect(snapshot.readAt == .seconds(10))
        #expect(snapshot.list.nowPlaying.count == 1)
        clock.advance(by: .seconds(301))
        #expect(await client.age(of: snapshot) == .seconds(301))
    }
}

@Suite("Cancellation")
struct CancellationTests {
    @Test("Cancelling a request in flight frees the slot for the next one")
    func inFlightFreesSlot() async throws {
        let transport = HangingTransport(hanging: ["/hang"])
        let queue = RequestQueue(transport: transport, clock: TestClock())
        let stuck = Task { try await queue.send(get("/hang")) }
        #expect(await eventually { await transport.started == ["/hang"] })
        let next = Task { try await queue.send(get("/next")) }
        await settle()
        #expect(await transport.started == ["/hang"])

        stuck.cancel()
        await #expect(throws: CancellationError.self) { try await stuck.value }
        _ = try await next.value
        #expect(await transport.started == ["/hang", "/next"])
        #expect(await transport.cancelled == ["/hang"])
    }

    @Test("A request withdrawn in flight keeps the slot until its transport call has ended")
    func withdrawnKeepsSlot() async throws {
        let transport = FakeTransport()
        await transport.gate()
        let queue = RequestQueue(transport: transport, clock: TestClock())
        let first = Task { try await queue.send(get("/a")) }
        #expect(await eventually { await transport.waitingAtGate == 1 })
        let second = Task { try await queue.send(get("/b")) }
        await settle()
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        await settle()
        #expect(await transport.paths == ["GET /a"])
        await transport.releaseAll()
        _ = try await second.value
        #expect(await transport.paths == ["GET /a", "GET /b"])
        #expect(await transport.maxInFlight == 1)
    }

    @Test("A move behind a seek whose headers never came goes out when the seek is cancelled")
    func seekDoesNotBlockMove() async throws {
        let transport = HangingTransport(hanging: ["/api/board/seek"])
        let (client, _) = makeClient(transport)
        let seek = await client.seekRealTime(minutes: 10, increment: 0, rated: false, color: .random)
        let reader = Task { for try await _ in seek {} }
        #expect(await eventually { await transport.started == ["/api/board/seek"] })
        let move = Task { try await client.move(gameID: "g", uci: "e2e4") }
        await settle()
        reader.cancel()
        try await move.value
        #expect(await transport.started == ["/api/board/seek", "/api/board/game/g/move/e2e4"])
        #expect(await client.seeksOpened == 0)
    }

    @Test("Cancelling a queued request answers it once and it never reaches the wire")
    func queuedCancel() async throws {
        let transport = FakeTransport()
        await transport.gate()
        let queue = RequestQueue(transport: transport, clock: TestClock())
        let first = Task { try await queue.send(get("/a")) }
        #expect(await eventually { await transport.waitingAtGate == 1 })
        let second = Task { try await queue.send(get("/b")) }
        await settle()
        second.cancel()
        await #expect(throws: CancellationError.self) { try await second.value }
        await transport.releaseAll()
        _ = try await first.value
        await settle()
        #expect(await transport.paths == ["GET /a"])
    }

    @Test("A stream open cancelled in flight does not keep the event slot")
    func openCancelled() async throws {
        let transport = HangingTransport(hanging: ["/api/stream/event"])
        let (client, _) = makeClient(transport)
        let events = await client.events()
        let reader = Task { for try await _ in events {} }
        #expect(await eventually { await transport.started.count == 1 })
        reader.cancel()
        _ = try? await reader.value
        #expect(await eventually { await !client.isEventStreamOpen })
        let again = await client.events()
        let second = Task { () -> Error? in
            do { for try await _ in again {}; return nil } catch { return error }
        }
        #expect(await eventually { await transport.started.count == 2 })
        second.cancel()
        #expect(await second.value == nil)
    }
}

@Suite("Event slot")
struct EventSlotTests {
    @Test("A consumer that stops and asks again at once is not told a stream is open")
    func immediateReuse() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in Reply(status: 200) }
        let (client, _) = makeClient(transport)
        for round in 1...5 {
            let stream = await client.events()
            let reader = Task { () -> Error? in
                do { for try await _ in stream {}; return nil } catch { return error }
            }
            #expect(await eventually { await transport.openedStreams == round })
            reader.cancel()
            #expect(await reader.value == nil)
        }
    }

    @Test("A dropped stream that was never read frees the slot")
    func dropped() async {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        do {
            let stream = await client.events()
            withExtendedLifetime(stream) {}
        }
        #expect(await eventually { await !client.isEventStreamOpen })
    }

    @Test("The slot is free after the stream dies and after a stream with an unreadable line ends")
    func freedOnEnd() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        await transport.reply { _ in Reply(status: 200) }
        let (client, _) = makeClient(transport, clock: clock)
        let silent = await client.events()
        let dead = Task { for try await _ in silent {} }
        #expect(await eventually { clock.sleeperCount >= 1 })
        clock.advance(by: .seconds(15))
        await #expect(throws: LichessError.streamDead) { try await dead.value }
        #expect(await !client.isEventStreamOpen)

        await transport.reply { _ in Reply(status: 200, lines: ["not json"]) }
        let bad = await client.events()
        let ended = Task { for try await _ in bad {} }
        #expect(await eventually { await transport.openedStreams == 2 })
        #expect(await eventually { await client.unreadableLines == 1 })
        #expect(await client.isEventStreamOpen)
        await transport.handle(1).finish()
        try await ended.value
        #expect(await !client.isEventStreamOpen)
    }

    @Test("The client reopens the event stream at once, then after 1 seconds, with the slot free each time")
    func clientReopens() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        await transport.reply { _ in Reply(status: 200) }
        let (client, _) = makeClient(transport, clock: clock)
        let stream = await client.eventsReopening()
        let reader = Task { () -> Error? in
            do { for try await _ in stream {}; return nil } catch { return error }
        }
        #expect(await eventually { await transport.openedStreams == 1 })
        #expect(await eventually { clock.pendingDeadlines.contains(.seconds(15)) })
        clock.advance(by: .seconds(15))
        #expect(await eventually { await transport.openedStreams == 2 })

        #expect(await eventually { clock.pendingDeadlines.contains(.seconds(15)) })
        clock.advance(by: .seconds(15))
        #expect(await eventually { clock.pendingDeadlines.contains(.seconds(1)) })
        #expect(await transport.openedStreams == 2)
        clock.advance(by: .seconds(1))
        #expect(await eventually { await transport.openedStreams == 3 })
        reader.cancel()
        #expect(await reader.value == nil)
    }

    @Test("The client reopens a dead game stream and one that ends while the game is on, and leaves a finished one finished")
    func gameReopens() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        await transport.reply { _ in Reply(status: 200) }
        let (client, _) = makeClient(transport, clock: clock)
        let stream = await client.gameEventsReopening(id: "abcdefgh")
        let reader = Task { for try await _ in stream {} }
        #expect(await eventually { await transport.openedStreams == 1 })
        #expect(await eventually { clock.pendingDeadlines.contains(.seconds(15)) })
        clock.advance(by: .seconds(15))
        #expect(await eventually { await transport.openedStreams == 2 })
        await transport.handle(1).yield(Self.state("started"))
        await transport.handle(1).finish()
        #expect(await eventually { clock.pendingDeadlines.contains(.seconds(1)) })
        clock.advance(by: .seconds(1))
        #expect(await eventually { await transport.openedStreams == 3 })
        await transport.handle(2).yield(Self.state("mate"))
        await transport.handle(2).finish()
        _ = try await reader.value
        await settle()
        #expect(await transport.openedStreams == 3)
    }

    @Test("A game stream that keeps ending cleanly while the game is on is reopened three times, then taken as ended")
    func cleanEndsAreBounded() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        await transport.reply { _ in Reply(status: 200, lines: [Self.state("started")]) }
        let (client, _) = makeClient(transport, clock: clock)
        let stream = await client.gameEventsReopening(id: "abcdefgh")
        let reader = Task { for try await _ in stream {} }
        let waits: [Duration?] = [nil, .seconds(1), .seconds(2)]
        for index in 0...3 {
            #expect(await eventually { await transport.openedStreams == index + 1 })
            await settle()
            await transport.handle(index).finish()
            if index < 3, let wait = waits[index] {
                #expect(await eventually { clock.pendingDeadlines.contains(wait) })
                clock.advance(by: wait)
            }
        }
        _ = try await reader.value
        await settle()
        #expect(await transport.openedStreams == 4)
    }

    private static func state(_ status: String) -> String {
        String(decoding: Fixture.data("game-gameState"), as: UTF8.self).replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\"status\":\"started\"", with: "\"status\":\"\(status)\"")
    }
}

@Suite("Rate limit")
struct RateLimitTests {
    @Test("A move that gets the 429 is not retried, and the next queued move goes first after the hold")
    func moveGetsTheHold() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let (client, _) = makeClient(transport, clock: clock)
        let calls = Locked(0)
        await transport.reply { _ in calls.withValue { $0 += 1; return $0 } == 1 ? .text("{}", status: 429) : .ok }
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) {
            try await client.move(gameID: "g", uci: "e2e4")
        }
        let list = Task { try await client.resign(gameID: "list") }
        #expect(await eventually { clock.sleeperCount == 1 })
        await settle()
        let move = Task { try await client.move(gameID: "g", uci: "d2d4") }
        await settle()
        clock.advance(by: .seconds(60))
        try await list.value
        try await move.value
        #expect(await transport.paths == [
            "POST /api/board/game/g/move/e2e4", "POST /api/board/game/g/move/d2d4", "POST /api/board/game/list/resign",
        ])
    }

    @Test("A 429, then a 400, then a 429 waits 60 seconds again and does not double")
    func resetByOtherStatus() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let queue = RequestQueue(transport: transport, clock: clock)
        let statuses = Locked([429, 400, 429])
        await transport.reply { _ in
            Reply(status: statuses.withValue { $0.isEmpty ? 200 : $0.removeFirst() }, body: Data("{}".utf8))
        }
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await queue.send(get("/x")) }
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(60))
        #expect(await eventually { await queue.currentHold == nil })
        _ = try await queue.send(get("/x"))
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await queue.send(get("/x")) }
    }

    @Test("A 429 on a stream open holds the next data call until the hold ends")
    func streamOpenThenData() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let queue = RequestQueue(transport: transport, clock: clock)
        await transport.reply { $0.url!.path == "/stream" ? .text("{}", status: 429) : .ok }
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await queue.openStream(get("/stream")) }
        let data = Task { try await queue.send(get("/data")) }
        #expect(await eventually { clock.sleeperCount == 1 })
        await settle()
        #expect(await transport.paths == ["GET /stream"])
        clock.advance(by: .seconds(60))
        _ = try await data.value
        #expect(await transport.paths == ["GET /stream", "GET /data"])
    }

    @Test("A hold ends at the injected clock's time, not the system's")
    func holdUntil() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let queue = RequestQueue(transport: transport, clock: clock)
        await transport.reply { _ in .text("{}", status: 429) }
        clock.advance(by: .seconds(100))
        #expect(await queue.elapsed == .seconds(100))
        _ = try? await queue.send(get("/x"))
        let hold = try #require(await queue.currentHold)
        #expect(hold.until == .seconds(160))
        #expect(hold.wait == .seconds(60))
    }
}

@Suite("Watchdog")
struct WatchdogTests {
    @Test("A line at 14.99 seconds of silence keeps the stream alive past the 15 second mark")
    func lateLine() async {
        let clock = TestClock()
        let (source, handle) = AsyncThrowingStream<String, Error>.makeStream()
        let watched = StreamLiveness.watch(source, clock: clock)
        let seen = Locked(0)
        let reader = Task { () -> Error? in
            do { for try await _ in watched { seen.withValue { $0 += 1 } }; return nil } catch { return error }
        }
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .milliseconds(14990))
        handle.yield("late")
        #expect(await eventually { seen.value == 1 })
        clock.advance(by: .milliseconds(20))
        await settle()
        clock.advance(by: .seconds(14))
        await settle()
        #expect(seen.value == 1)
        handle.finish()
        #expect(await reader.value == nil)
    }
}
