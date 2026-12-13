import Foundation
import Lichess
import Testing

@Suite("Client requests")
struct ClientTests {
    private func last(_ transport: FakeTransport) async -> URLRequest { await transport.requests.last! }

    @Test("Every request carries the User-Agent, the bearer token and the version")
    func headers() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("account") }
        let (client, _) = makeClient(transport, appVersion: "1.2")
        _ = try await client.account()
        var request = await last(transport)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Bedford/1.2")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_secret")
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://lichess.org/api/account")

        await transport.reply { _ in .ok }
        try await client.resign(gameID: "abcdefgh")
        request = await last(transport)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Bedford/1.2 (Bobby)")
    }

    @Test("Without a token nothing is sent")
    func signedOut() async {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport, token: nil)
        await #expect(throws: LichessError.notSignedIn) { try await client.playing() }
        #expect(await transport.requests.isEmpty)
    }

    @Test("The playing list asks for fifty")
    func playing() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("playing-user") }
        let (client, _) = makeClient(transport)
        let list = try await client.playing()
        #expect(list.nowPlaying.count == 1)
        #expect(await last(transport).url?.absoluteString == "https://lichess.org/api/account/playing?nb=50")
    }

    @Test("Finished games are read as ndjson, with max, after the account call names the user")
    func finishedGames() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        await #expect(throws: LichessError.notSignedIn) { try await client.finishedGames(max: 10) }

        await transport.reply { _ in .json("account") }
        _ = try await client.account()
        let one = String(decoding: Fixture.data("finished-recorded"), as: UTF8.self)
        await transport.reply { _ in .text(one + "\n\n" + one + "\n") }
        let games = try await client.finishedGames(max: 10)
        #expect(games.count == 2)
        let request = await last(transport)
        #expect(request.url?.path == "/api/games/user/Bobby")
        #expect(request.url?.query == "finished=true&max=10")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/x-ndjson")
    }

    @Test("A move goes on the path as sent, in the king two squares form, and offeringDraw only when true")
    func move() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        try await client.move(gameID: "abcdefgh", uci: "e1g1")
        var request = await last(transport)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://lichess.org/api/board/game/abcdefgh/move/e1g1")
        try await client.move(gameID: "abcdefgh", uci: "e7e8q", offeringDraw: true)
        request = await last(transport)
        #expect(request.url?.absoluteString == "https://lichess.org/api/board/game/abcdefgh/move/e7e8q?offeringDraw=true")
    }

    @Test("A correspondence seek posts days, rated and color and returns the receipt")
    func correspondenceSeek() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("seek-receipt") }
        let (client, _) = makeClient(transport)
        let receipt = try await client.seekCorrespondence(days: 3, rated: false, color: .white)
        #expect(receipt.id == "7EtWq30e")
        let request = await last(transport)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/board/seek")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(formFields(request) == ["days": "3", "rated": "false", "color": "white"])
    }

    @Test("A real-time seek always sends the increment, even 0, and is held outside the queue")
    func realTimeSeek() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in Reply(status: 200) }
        let (client, queue) = makeClient(transport)
        let seek = await client.seekRealTime(minutes: 10, increment: 0, rated: false, color: .random)
        let waiting = Task { for try await _ in seek {} }
        #expect(await eventually { await transport.openedStreams == 1 })
        #expect(formFields(await last(transport)) == ["time": "10", "increment": "0", "rated": "false", "color": "random"])

        await transport.reply { _ in .ok }
        _ = try await queue.send(get("/api/account"), priority: .move)
        #expect(await transport.requests.count == 2)

        let fraction = await client.seekRealTime(minutes: 7.5, increment: 2, rated: true, color: .black)
        let other = Task { for try await _ in fraction {} }
        #expect(await eventually { await transport.requests.count == 3 })
        let fields = formFields(await last(transport))
        #expect(fields["time"] == "7.5" && fields["increment"] == "2" && fields["rated"] == "true")

        await transport.handle(0).finish()
        _ = try await waiting.value
        other.cancel()
    }

    @Test("Cancelling a real-time seek closes its stream")
    func cancelSeek() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in Reply(status: 200) }
        let (client, _) = makeClient(transport)
        let seek = await client.seekRealTime(minutes: 15, increment: 10, rated: false, color: .random)
        let reader = Task { for try await _ in seek {} }
        #expect(await eventually { await transport.openedStreams == 1 })
        reader.cancel()
        _ = try? await reader.value
        #expect(await eventually { await transport.hasClosed(0) })
    }

    @Test("A challenge to a person posts clock.limit and clock.increment in seconds")
    func challengeUser() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("challenge-created") }
        let (client, _) = makeClient(transport)
        let made = try await client.challenge(
            user: "mary", ChallengeRequest(time: .realTime(limitSeconds: 600, incrementSeconds: 5), color: .black)
        )
        #expect(made.id == "izWCR8aa")
        let request = await last(transport)
        #expect(request.url?.path == "/api/challenge/mary")
        #expect(formFields(request) == ["clock.limit": "600", "clock.increment": "5", "rated": "false", "color": "black"])

        _ = try await client.challenge(user: "mary", ChallengeRequest(time: .correspondence(days: 2), rated: true))
        #expect(formFields(await last(transport))["days"] == "2")
        #expect(formFields(await last(transport))["clock.limit"] == nil)

        _ = try await client.challenge(user: "mary", ChallengeRequest(time: .unlimited))
        let unlimited = formFields(await last(transport))
        #expect(unlimited["days"] == nil && unlimited["clock.limit"] == nil)
    }

    @Test("A challenge to the AI posts the level and the clock")
    func challengeAI() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in Reply(status: 201, body: Data("{}".utf8)) }
        let (client, _) = makeClient(transport)
        try await client.challengeAI(level: 4, ChallengeRequest(time: .correspondence(days: 3), color: .white))
        let request = await last(transport)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/challenge/ai")
        #expect(formFields(request) == ["level": "4", "days": "3", "color": "white"])
    }

    @Test("Accept and decline, with the reason in the form")
    func acceptDecline() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        try await client.acceptChallenge(id: "qUfdwN17")
        #expect(await last(transport).url?.path == "/api/challenge/qUfdwN17/accept")
        #expect(await last(transport).httpMethod == "POST")
        try await client.declineChallenge(id: "qUfdwN17", reason: .tooFast)
        let request = await last(transport)
        #expect(request.url?.path == "/api/challenge/qUfdwN17/decline")
        #expect(formFields(request) == ["reason": "tooFast"])
        try await client.declineChallenge(id: "qUfdwN17")
        #expect(formFields(await last(transport)) == ["reason": "generic"])
    }

    @Test("Draw and takeback answers go as yes and no")
    func drawAndTakeback() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        try await client.draw(gameID: "g1", accept: true)
        try await client.draw(gameID: "g1", accept: false)
        try await client.takeback(gameID: "g1", accept: true)
        try await client.takeback(gameID: "g1", accept: false)
        #expect(await transport.paths == [
            "POST /api/board/game/g1/draw/yes", "POST /api/board/game/g1/draw/no",
            "POST /api/board/game/g1/takeback/yes", "POST /api/board/game/g1/takeback/no",
        ])
    }

    @Test("Resign, abort and token revocation")
    func commands() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in Reply(status: 204) }
        let (client, _) = makeClient(transport)
        try await client.resign(gameID: "g1")
        try await client.abort(gameID: "g1")
        try await client.revokeToken()
        #expect(await transport.paths == [
            "POST /api/board/game/g1/resign", "POST /api/board/game/g1/abort", "DELETE /api/token",
        ])
        #expect(await last(transport).value(forHTTPHeaderField: "Authorization") == "Bearer lip_secret")
    }

    @Test("A 401 becomes the one error the app acts on")
    func unauthorized() async {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{\"error\":\"No such token\"}", status: 401) }
        let (client, _) = makeClient(transport)
        await #expect(throws: LichessError.unauthorized) { try await client.playing() }
        await #expect(throws: LichessError.unauthorized) { try await client.move(gameID: "g", uci: "e2e4") }
    }

    @Test("A refusal carries the server's own words")
    func serverText() async {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{\"error\":\"Piece on e2 cannot move to e5\"}", status: 400) }
        let (client, _) = makeClient(transport)
        await #expect(throws: LichessError.http(status: 400, message: "Piece on e2 cannot move to e5")) {
            try await client.move(gameID: "g", uci: "e2e5")
        }
        await transport.reply { _ in .text("{\"error\":{\"days\":[\"Invalid value\"]}}", status: 400) }
        await #expect(throws: LichessError.http(status: 400, message: "Invalid value")) {
            _ = try await client.seekCorrespondence(days: 4, rated: false, color: .random)
        }
        await transport.reply { _ in .text("Not found", status: 404) }
        await #expect(throws: LichessError.http(status: 404, message: "Not found")) { try await client.abort(gameID: "g") }
    }

    @Test("A 429 on a data call is reported with the wait, and the next call waits")
    func rateLimitedCall() async {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{}", status: 429) }
        let (client, queue) = makeClient(transport)
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await client.playing() }
        #expect(await queue.currentHold?.wait == .seconds(60))
    }

    @Test("A 429 on opening a stream holds the queue and reaches the stream's reader")
    func rateLimitedStream() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{\"error\":\"Please don't poll this endpoint\"}", status: 429) }
        let (client, queue) = makeClient(transport)
        let events = await client.events()
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { for try await _ in events {} }
        #expect(await queue.currentHold != nil)
        #expect(await eventually { await !client.isEventStreamOpen })
    }

    @Test("A refused stream open carries the server's text")
    func refusedStream() async {
        let transport = FakeTransport()
        await transport.reply { _ in .text("{\"error\":\"This game cannot be played with the Board API.\"}", status: 400) }
        let (client, _) = makeClient(transport)
        let stream = await client.gameEvents(id: "abcdefgh")
        await #expect(throws: LichessError.http(status: 400, message: "This game cannot be played with the Board API.")) {
            for try await _ in stream {}
        }
        #expect(await transport.paths == ["GET /api/board/game/stream/abcdefgh"])
    }

    @Test("The event stream decodes lines and skips the blank keep-alive")
    func eventStream() async throws {
        let transport = FakeTransport()
        let start = String(decoding: Fixture.data("event-gameStart"), as: UTF8.self)
        let challenge = String(decoding: Fixture.data("event-challenge"), as: UTF8.self)
        await transport.reply { _ in Reply(status: 200, lines: [start, "", challenge, "", "  "]) }
        let (client, _) = makeClient(transport)
        let events = await client.events()
        let reader = Task { () -> [LichessEvent] in
            var seen: [LichessEvent] = []
            for try await event in events { seen.append(event) }
            return seen
        }
        #expect(await eventually { await transport.openedStreams == 1 })
        await settle()
        await transport.handle(0).finish()
        let seen = try await reader.value
        #expect(seen.count == 2)
        let request = await last(transport)
        #expect(request.url?.path == "/api/stream/event")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/x-ndjson")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Bedford/1.2")
    }

    @Test("The game stream decodes the whole game first, then states")
    func gameStream() async throws {
        let transport = FakeTransport()
        let full = String(decoding: Fixture.data("game-gameFull"), as: UTF8.self)
        let state = String(decoding: Fixture.data("game-gameState"), as: UTF8.self)
        await transport.reply { _ in Reply(status: 200, lines: [full, "", state]) }
        let (client, _) = makeClient(transport)
        let stream = await client.gameEvents(id: "qP8XaFtN")
        let reader = Task { () -> [GameStreamEvent] in
            var seen: [GameStreamEvent] = []
            for try await event in stream { seen.append(event) }
            return seen
        }
        #expect(await eventually { await transport.openedStreams == 1 })
        await settle()
        await transport.handle(0).finish()
        let seen = try await reader.value
        guard seen.count == 2, case .gameFull = seen[0], case .gameState = seen[1] else {
            Issue.record("expected gameFull then gameState, got \(seen)")
            return
        }
    }

    @Test("A line that is not JSON is passed over and counted, and the stream goes on to its own end")
    func badLine() async throws {
        let transport = FakeTransport()
        let full = String(decoding: Fixture.data("game-gameFull"), as: UTF8.self).replacingOccurrences(of: "\n", with: "")
        let state = String(decoding: Fixture.data("game-gameState"), as: UTF8.self).replacingOccurrences(of: "\n", with: "")
        await transport.reply { _ in Reply(status: 200, lines: [full, "not json", state]) }
        let (client, _) = makeClient(transport)
        let stream = await client.gameEvents(id: "abcdefgh")
        let reader = Task { () -> Int in
            var count = 0
            for try await _ in stream { count += 1 }
            return count
        }
        #expect(await eventually { await transport.openedStreams == 1 })
        await settle()
        await transport.handle(0).finish()
        #expect(try await reader.value == 2)
        #expect(await client.unreadableLines == 1)
    }

    @Test("A game stream whose first line cannot be read ends with the decoding error, not a wait")
    func unreadableFirstLine() async throws {
        let transport = FakeTransport()
        let state = String(decoding: Fixture.data("game-gameState"), as: UTF8.self).replacingOccurrences(of: "\n", with: "")
        await transport.reply { _ in Reply(status: 200, lines: ["<html>502</html>", state]) }
        let (client, _) = makeClient(transport)
        let stream = await client.gameEventsReopening(id: "abcdefgh")
        let reader = Task { () -> Error? in
            do { for try await _ in stream {}; return nil } catch { return error }
        }
        guard case .decoding? = await reader.value as? LichessError else {
            Issue.record("expected the decoding error")
            return
        }
        #expect(await transport.openedStreams == 1)
        #expect(await client.unreadableLines == 1)
    }
}
