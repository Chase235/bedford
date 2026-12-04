import Foundation
import Testing

@testable import Lichess

/// What a first live sign-in meets: the spec's own bodies, values Bedford has not seen, and lines it cannot read.
@Suite("The live path")
struct LivePathTests {
    private func json(_ text: String) -> Data { Data(text.utf8) }
    private func line(_ name: String) -> String {
        let object = try! JSONSerialization.jsonObject(with: Fixture.data(name))
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    // The spec's example bodies

    @Test("The spec's account example decodes")
    func specAccount() throws {
        let account = try Fixture.decode(Account.self, "spec-account-getMyProfile")
        #expect(account.id == "bobby")
        #expect(account.username == "Bobby")
        #expect(account.count?.playing == 0)
        #expect(account.perfs?["correspondence"]?.rating == 1648)
    }

    @Test("The spec's playing lists decode with every game kept", arguments: ["ai", "anon", "user"])
    func specPlaying(kind: String) throws {
        let list = try Fixture.decode(PlayingList.self, "spec-account-playing-\(kind)")
        #expect(list.unreadable == 0)
        #expect(!list.nowPlaying.isEmpty)
        #expect(list.nowPlaying.allSatisfy { !$0.gameId.isEmpty && !$0.fen.isEmpty })
    }

    @Test(
        "Every example line of the event stream decodes to its own case",
        arguments: ["gameStart", "gameStart-ai", "gameFinish", "gameFinish-ai", "challenge", "challengeCanceled", "challengeDeclined"]
    )
    func specEvents(name: String) throws {
        let event = try Fixture.decode(LichessEvent.self, "spec-stream-\(name)")
        if case .unknown = event { Issue.record("\(name) decoded as unknown") }
    }

    @Test("Every example line of the game stream decodes to its own case", arguments: ["gameFull", "gameState", "chatLine", "opponentGone"])
    func specGameLines(name: String) throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: Fixture.data("spec-board-streamBoardGameState-\(name)")) as? [String: Any])
        // The spec's gameFull example leaves out `type`, which the server always writes.
        object["type"] = object["type"] ?? name
        let event = try JSONDecoder().decode(GameStreamEvent.self, from: JSONSerialization.data(withJSONObject: object))
        if case .unknown = event { Issue.record("\(name) decoded as unknown") }
    }

    @Test("The spec's challenge bodies and the finished game export decode")
    func specChallengesAndExport() throws {
        _ = try Fixture.decode(Challenge.self, "spec-challenges-createChallenge")
        _ = try Fixture.decode(Challenge.self, "spec-challenges-showOneChallenge")
        let lists = try Fixture.decode([String: [Challenge]].self, "spec-challenges-listYourChallenges")
        #expect(lists["in"] != nil && lists["out"] != nil)
        let game = try Fixture.decode(FinishedGame.self, "spec-games-apiGamesUserJson")
        #expect(game.id == "BLce71aZ")
    }

    @Test("The token endpoint's answer decodes with and without an expiry")
    func tokenAnswer() throws {
        let full = try JSONDecoder().decode(
            TokenResponse.self, from: json(#"{"token_type":"Bearer","access_token":"lio_x","expires_in":31536000}"#))
        #expect(full.accessToken == "lio_x" && full.expiresIn == 31_536_000)
        let bare = try JSONDecoder().decode(TokenResponse.self, from: json(#"{"token_type":"Bearer","access_token":"lio_y"}"#))
        #expect(bare.expiresIn == nil)
        #expect("\(full)" == "TokenResponse(redacted)")
    }

    // Values Bedford has not seen, and fields left out

    @Test("An account with only a name signs in, and a perf or count of another shape is dropped, not fatal")
    func leanAccount() throws {
        let bare = try JSONDecoder().decode(Account.self, from: json(#"{"id":"bobby","username":"Bobby"}"#))
        #expect(bare.count == nil && bare.perfs == nil)
        let odd = try JSONDecoder().decode(Account.self, from: json("""
        {"id":"bobby","username":"Bobby","title":"XX","patron":3,"createdAt":"long ago","count":{"playing":"two"},
         "perfs":{"blitz":{"games":1,"rating":1500},"storm":{"runs":44,"score":60},"future":"words","rapid":{"rating":1612.5}}}
        """))
        #expect(odd.username == "Bobby")
        #expect(odd.title == "XX")
        #expect(odd.patron == nil && odd.createdAt == nil && odd.count == nil)
        #expect(odd.perfs?["blitz"]?.rating == 1500)
        #expect(odd.perfs?["storm"] != nil)
        #expect(odd.perfs?["future"] == nil && odd.perfs?["rapid"] == nil)
    }

    private let leanGame = #"{"gameId":"aaaaaaaa","fen":"8/8/8/8/8/8/8/8 w - - 0 1","color":"white","variant":{"key":"newVariant","name":"New"},"speed":"hyperSlow","isMyTurn":true}"#

    @Test("A playing game with only what a row needs decodes, with unseen speed, variant, source and status")
    func leanPlayingGame() throws {
        let game = try JSONDecoder().decode(NowPlayingGame.self, from: json(leanGame))
        #expect(game.fullId == "aaaaaaaa" && game.lastMove == "" && game.opponent.username == nil && game.secondsLeft == nil)
        #expect(game.speed == "hyperSlow" && game.variant.key == "newVariant")
        let odd = try JSONDecoder().decode(NowPlayingGame.self, from: json(
            String(leanGame.dropLast()) + #","source":null,"status":{"id":99,"name":"brandNew"},"perf":"hyperSlow","opponent":{"id":null,"username":"Stockfish level 9","ai":9},"secondsLeft":"soon"}"#))
        #expect(odd.source == "" && odd.status.name == "brandNew" && odd.opponent.ai == 9 && odd.secondsLeft == nil)
    }

    @Test("One game Bedford cannot read is left out and counted, and the rest of the list stays")
    func lossyPlayingList() throws {
        let list = try JSONDecoder().decode(PlayingList.self, from: json(
            #"{"nowPlaying":[\#(leanGame),{"gameId":"bbbbbbbb","color":"purple"},7,\#(leanGame)]}"#))
        #expect(list.nowPlaying.count == 2)
        #expect(list.unreadable == 2)
        #expect(list.nbMyTurn == 2)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(PlayingList.self, from: json(#"{"nbMyTurn":0}"#)) }
    }

    @Test("A time control with only its type decodes, and an unseen type reads as no clock")
    func leanTimeControl() throws {
        func read(_ text: String) throws -> ChallengeTimeControl { try JSONDecoder().decode(ChallengeTimeControl.self, from: json(text)) }
        #expect(try read(#"{"type":"clock"}"#) == .clock(limit: 0, increment: 0, show: "0+0"))
        #expect(try read(#"{"type":"clock","limit":600,"increment":5}"#) == .clock(limit: 600, increment: 5, show: "10+5"))
        #expect(try read(#"{"type":"correspondence"}"#) == .correspondence(daysPerTurn: 0))
        #expect(try read(#"{"type":"hourglass"}"#) == .unlimited)
    }

    @Test("Unseen status, speed, variant, perf, title and source values decode on both streams")
    func unseenValues() throws {
        let state = try JSONDecoder().decode(GameStreamEvent.self, from: json(
            #"{"type":"gameState","moves":"","wtime":2147483647,"btime":2147483647,"winc":0,"binc":0,"status":"adjudicated"}"#))
        guard case .gameState(let read) = state else { Issue.record("not a gameState"); return }
        #expect(read.status == "adjudicated" && read.winner == nil)
        let full = try JSONDecoder().decode(GameStreamEvent.self, from: json("""
        {"type":"gameFull","id":"aaaaaaaa","variant":{"key":"newVariant","name":"New"},"speed":"hyperSlow","perf":{"name":"Hyper"},
         "rated":false,"createdAt":1,"white":{"aiLevel":3},"black":{"id":"b","name":"B","title":"ZZ","rating":1500},"initialFen":"startpos",
         "state":{"type":"gameState","moves":"","wtime":1,"btime":1,"winc":0,"binc":0,"status":"started"},"somethingNew":[1,2]}
        """))
        guard case .gameFull(let game) = full else { Issue.record("not a gameFull"); return }
        #expect(game.clock == nil && game.daysPerTurn == nil && game.white.name == nil && game.black.title == "ZZ")
        let start = try JSONDecoder().decode(LichessEvent.self, from: json(#"{"type":"gameStart","game":{"fullId":"aaaaaaaabbbb","gameId":"aaaaaaaa"}}"#))
        guard case .gameStart(let info) = start else { Issue.record("not a gameStart"); return }
        #expect(info.color == nil && info.opponent == nil)
        let odd = try JSONDecoder().decode(LichessEvent.self, from: json(
            #"{"type":"gameFinish","game":{"fullId":"aaaaaaaabbbb","gameId":"aaaaaaaa","source":"teleport","speed":"hyperSlow","perf":"hyper","status":{"id":99,"name":"brandNew"},"variant":{"key":"newVariant","name":"New"}}}"#))
        guard case .gameFinish(let finished) = odd else { Issue.record("not a gameFinish"); return }
        #expect(finished.status?.name == "brandNew" && finished.source == "teleport")
        #expect(try JSONDecoder().decode(LichessEvent.self, from: json(#"{"type":"tournamentStart","x":1}"#)) == .unknown(type: "tournamentStart"))
        #expect(try JSONDecoder().decode(GameStreamEvent.self, from: json(#"{"type":"clockPaused"}"#)) == .unknown(type: "clockPaused"))
    }

    // Lines Bedford cannot read

    private func read<T: Sendable>(_ stream: AsyncThrowingStream<T, Error>, _ transport: FakeTransport) async throws -> [T] {
        let reader = Task { () -> [T] in
            var seen: [T] = []
            for try await value in stream { seen.append(value) }
            return seen
        }
        #expect(await eventually { await transport.openedStreams == 1 })
        await settle()
        await transport.handle(0).finish()
        return try await reader.value
    }

    @Test("The event stream passes over lines it cannot read, counts them and delivers the lines after")
    func eventStreamSkips() async throws {
        let transport = FakeTransport()
        let start = line("event-gameStart"), challenge = line("event-challenge")
        let cut = String(challenge.prefix(challenge.count / 2))
        await transport.reply { _ in
            Reply(status: 200, lines: ["not json", start, "", #"{"type":"gameStart"}"#, "<html>502</html>", challenge, cut])
        }
        let (client, _) = makeClient(transport)
        let seen = try await read(await client.events(), transport)
        #expect(seen.count == 2)
        #expect(await client.unreadableLines == 4)
        #expect(await !client.isEventStreamOpen)
    }

    @Test("The game stream passes over a line it cannot read and still delivers the next state")
    func gameStreamSkips() async throws {
        let transport = FakeTransport()
        let full = line("game-gameFull"), state = line("game-gameState")
        await transport.reply { _ in Reply(status: 200, lines: [full, #"{"type":"gameState","moves":7}"#, "", state]) }
        let (client, _) = makeClient(transport)
        let seen = try await read(await client.gameEvents(id: "qP8XaFtN"), transport)
        guard seen.count == 2, case .gameFull = seen[0], case .gameState = seen[1] else {
            Issue.record("expected gameFull then gameState, got \(seen)")
            return
        }
        #expect(await client.unreadableLines == 1)
    }

    @Test("A stream cut in the middle of a line reopens, because the half line is passed over, not fatal")
    func halfLineReopens() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let start = line("event-gameStart")
        await transport.reply { _ in Reply(status: 200, lines: [String(start.prefix(40))]) }
        let (client, _) = makeClient(transport, clock: clock)
        let stream = await client.eventsReopening()
        let reader = Task { () -> Int in
            var count = 0
            do { for try await _ in stream { count += 1 } } catch { return -1 }
            return count
        }
        #expect(await eventually { await transport.openedStreams == 1 })
        await settle()
        await transport.reply { _ in Reply(status: 200, lines: [start]) }
        await transport.handle(0).finish()
        #expect(await eventually { await transport.openedStreams == 2 })
        await settle()
        reader.cancel()
        #expect(await reader.value == 1)
        #expect(await client.unreadableLines == 1)
    }

    @Test("One finished game Bedford cannot read is left out and counted, and the others are returned")
    func finishedSkips() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        await transport.reply { _ in .json("account") }
        _ = try await client.account()
        let one = line("finished-recorded")
        await transport.reply { _ in .text(one + "\n{\"id\":\"zzzzzzzz\"}\nnot json\n\r\n" + one + "\n") }
        let games = try await client.finishedGames(max: 10)
        #expect(games.count == 2)
        #expect(await client.unreadableLines == 2)
    }

    @Test("A playing list with one unreadable game returns the rest and counts the one")
    func playingSkips() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        let body = #"{"nbMyTurn":1,"nowPlaying":[\#(leanGame),{"gameId":"bbbbbbbb"}]}"#
        await transport.reply { _ in .text(body) }
        let list = try await client.playing()
        #expect(list.nowPlaying.map(\.gameId) == ["aaaaaaaa"])
        #expect(list.unreadable == 1)
        #expect(await client.unreadableLines == 1)
    }

    // The token exchange

    @Test("A refused code exchange says the server's sentence, saves no token and leaves the client signed out")
    func refusedExchange() async throws {
        let transport = FakeTransport()
        let store = MemoryTokenStore()
        let (client, _) = makeClient(transport, token: nil, store: store)
        await transport.reply { _ in
            .text(#"{"error":"invalid_grant","error_description":"hash of code_verifier does not match code_challenge"}"#, status: 400)
        }
        await #expect(throws: LichessError.http(status: 400, message: "hash of code_verifier does not match code_challenge")) {
            try await client.completeSignIn(code: "c", verifier: "v", state: "s", expectedState: "s")
        }
        #expect(try await store.load() == nil)
        await #expect(throws: LichessError.notSignedIn) { _ = try await client.account() }
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://lichess.org/api/token")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(formFields(request) == [
            "grant_type": "authorization_code", "code": "c", "code_verifier": "v", "redirect_uri": "app.bedford://oauth",
            "client_id": "bedford.board",
        ])
    }

    @Test("An answer of 200 that holds no token, and a state that differs, each fail without saving anything")
    func emptyExchange() async throws {
        let transport = FakeTransport()
        let store = MemoryTokenStore()
        let (client, _) = makeClient(transport, token: nil, store: store)
        await transport.reply { _ in .text("<html>maintenance</html>") }
        await #expect(throws: LichessError.self) {
            try await client.completeSignIn(code: "c", verifier: "v", state: "s", expectedState: "s")
        }
        await #expect(throws: LichessError.unauthorized) {
            try await client.completeSignIn(code: "c", verifier: "v", state: "other", expectedState: "s")
        }
        #expect(try await store.load() == nil)
        #expect(await transport.requests.count == 1)
    }

    @Test("A 429 on the code exchange is a hold with a wait, not a crash and not a token")
    func limitedExchange() async throws {
        let transport = FakeTransport()
        let store = MemoryTokenStore()
        let (client, queue) = makeClient(transport, token: nil, store: store)
        await transport.reply { _ in .text("", status: 429) }
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) {
            try await client.completeSignIn(code: "c", verifier: "v", state: "s", expectedState: "s")
        }
        #expect(try await store.load() == nil)
        #expect(await queue.currentHold != nil)
    }

    @Test("A token store that refuses to save fails the sign-in with its own error, and no account call follows")
    func storeRefuses() async throws {
        struct Refusing: TokenStore {
            func load() async throws -> String? { nil }
            func save(_ token: String) async throws { throw KeychainError(status: -25308) }
            func delete() async throws {}
        }
        let transport = FakeTransport()
        let queue = RequestQueue(transport: transport, clock: TestClock())
        let client = LichessClient(config: LichessConfig(), queue: queue, transport: transport, tokens: Refusing())
        await transport.reply { _ in .text(#"{"token_type":"Bearer","access_token":"lio_x"}"#) }
        await #expect(throws: KeychainError(status: -25308)) {
            try await client.completeSignIn(code: "c", verifier: "v", state: "s", expectedState: "s")
        }
        #expect(await transport.paths == ["POST /api/token"])
    }
}
