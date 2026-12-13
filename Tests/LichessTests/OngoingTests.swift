import Foundation
import Testing

@testable import Lichess

@Suite("Games in progress by id")
struct OngoingTests {
    private func body() -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ongoing-ids.ndjson")
        return String(decoding: try! Data(contentsOf: url), as: UTF8.self)
    }

    @Test("The opponent's deadline is the last move's time plus the days per move, and a clock game has none")
    func deadline() {
        let games = OngoingGame.page(ndjson: Data(body().utf8))
        #expect(games.map(\.id) == ["ongo0001", "ongo0002"], "a line that cannot be read is passed over")
        #expect(games[0].deadline == Date(timeIntervalSince1970: 1_794_500_000 + 3 * 86_400))
        #expect(games[1].deadline == nil)
        #expect(games[0].sans.count == 11 && games[0].sans.last == "Bf4")
    }

    @Test("One POST carries every id as plain text, asks for ndjson and leaves out clocks, evaluations and the opening")
    func request() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)
        await transport.reply { _ in .json("account") }
        _ = try await client.account()
        let text = body()
        await transport.reply { _ in .text(text) }
        let games = try await client.ongoing(ids: ["ongo0001", "ongo0002"])
        #expect(games.count == 2)
        let request = await transport.requests.last!
        #expect(request.httpMethod == "POST" && request.url?.path == "/api/games/export/_ids")
        #expect(request.url?.query == "moves=true&clocks=false&evals=false&opening=false")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/x-ndjson")
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "ongo0001,ongo0002")
        let sent = await transport.requests.count
        #expect(try await client.ongoing(ids: []).isEmpty)
        #expect(await transport.requests.count == sent, "no ids, no request")
    }
}
