import Foundation
import Lichess
import Testing

@Suite("Chat and claims on the wire")
struct WordsWireTests {
    private func last(_ transport: FakeTransport) async -> URLRequest { await transport.requests.last! }

    @Test("The player room is read as a list of text and user")
    func readsChat() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("game-chat") }
        let (client, _) = makeClient(transport)
        let lines = try await client.chat(gameID: "5IrD6Gzz")
        #expect(lines.map(\.user) == ["kenneth", "bobby", "lichess"])
        #expect(lines.first?.text == "Good luck")
        let request = await last(transport)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://lichess.org/api/board/game/5IrD6Gzz/chat")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_secret")
    }

    @Test("A line is posted to the player room as a form, and never to the spectators")
    func postsChat() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        try await client.postChat(gameID: "5IrD6Gzz", text: "  Thank you for the game!  ")
        let request = await last(transport)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/board/game/5IrD6Gzz/chat")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(formFields(request) == ["room": "player", "text": "Thank you for the game!"])
    }

    @Test("A line over 140 characters is cut, and an empty line is not sent")
    func chatLimit() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        try await client.postChat(gameID: "5IrD6Gzz", text: String(repeating: "a", count: 200))
        #expect(formFields(await last(transport))["text"]?.count == 140)
        try await client.postChat(gameID: "5IrD6Gzz", text: "   ")
        #expect(await transport.requests.count == 1)
    }

    @Test("Claiming a win and claiming a draw are bare posts")
    func claims() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        try await client.claimVictory(gameID: "5IrD6Gzz")
        try await client.claimDraw(gameID: "5IrD6Gzz")
        #expect(await transport.paths == [
            "POST /api/board/game/5IrD6Gzz/claim-victory", "POST /api/board/game/5IrD6Gzz/claim-draw",
        ])
        #expect(await last(transport).httpBody == nil)
    }

    @Test("A refused claim carries the status Lichess gave")
    func refusedClaim() async {
        let transport = FakeTransport()
        await transport.reply { _ in .text(#"{"error":"This is not the time to claim victory"}"#, status: 400) }
        let (client, _) = makeClient(transport)
        do {
            try await client.claimVictory(gameID: "5IrD6Gzz")
            Issue.record("The claim should have been refused.")
        } catch let error as LichessError {
            guard case .http(let status, _) = error else {
                Issue.record("Unexpected error \(error)")
                return
            }
            #expect(status == 400)
        } catch {
            Issue.record("Unexpected error \(error)")
        }
    }

    @Test("Chat and claims send nothing without a token")
    func signedOut() async {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport, token: nil)
        await #expect(throws: LichessError.notSignedIn) { try await client.postChat(gameID: "5IrD6Gzz", text: "hi") }
        await #expect(throws: LichessError.notSignedIn) { try await client.claimVictory(gameID: "5IrD6Gzz") }
        #expect(await transport.requests.isEmpty)
    }

    @Test("The stream says when the opponent is back")
    func opponentBack() throws {
        guard case .opponentGone(let gone) = try Fixture.decode(GameStreamEvent.self, "game-opponentBack") else {
            Issue.record("Not an opponentGone line.")
            return
        }
        #expect(gone.gone == false)
        #expect(gone.claimWinInSeconds == nil)
    }
}
