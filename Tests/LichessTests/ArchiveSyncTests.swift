import Foundation
import Testing

@testable import Lichess

private func game(_ index: Int, createdAt: Int64, status: String = "resign") -> FinishedGame {
    let white = FinishedPlayer(user: .init(id: "bobby", name: "Bobby"), rating: 1700, ratingDiff: nil, aiLevel: nil)
    let black = FinishedPlayer(user: .init(id: "other", name: "Other"), rating: 1600, ratingDiff: nil, aiLevel: nil)
    return FinishedGame(
        id: String(format: "g%07d", index), rated: false, variant: "standard", speed: "correspondence", perf: nil,
        createdAt: createdAt, lastMoveAt: createdAt + 1000, status: status, source: nil,
        players: .init(white: white, black: black), winner: .white, moves: "e4 e5", opening: nil, clocks: nil)
}

/// `count` games created one second apart, newest first, the newest at `from`.
private func page(_ count: Int, from: Int64) -> [FinishedGame] {
    (0..<count).map { game(Int(from / 1000) - $0, createdAt: from - Int64($0) * 1000) }
}

private func ndjson(_ name: String) -> String {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).ndjson")
    return String(decoding: try! Data(contentsOf: url), as: UTF8.self)
}

private func text(_ query: [(String, String)]) -> String { query.map { "\($0.0)=\($0.1)" }.joined(separator: "&") }

@Suite("Archive sync plan")
struct ArchivePlanTests {
    @Test("An empty archive asks for the newest page, then pages back by creation time until a short page")
    func firstFill() {
        var plan = ArchivePlan(holdings: ArchiveHoldings())
        #expect(plan.next() == .fill(until: nil))
        #expect(text(ArchiveStep.fill(until: nil).query) == "max=200&sort=dateDesc")

        let first = page(200, from: 9_000_000)
        plan.took(.fill(until: nil), page: first, fresh: 200)
        #expect(!plan.holdings.isFilled)
        let floor = first.last!.createdAt
        #expect(plan.next() == .fill(until: floor + 1))
        #expect(text(plan.next()!.query) == "max=200&sort=dateDesc&until=\(floor + 1)")

        // `until` is exclusive, so the page reaches one millisecond in and brings the boundary game again.
        let second = page(41, from: floor)
        plan.took(.fill(until: floor + 1), page: second, fresh: 40)
        #expect(plan.holdings.isFilled)
        #expect(plan.holdings.oldestCreatedAt == second.last!.createdAt)
        #expect(plan.holdings.newestCreatedAt == 9_000_000)
    }

    @Test("After the fill it asks once for games created since the newest held, oldest first, and then stops")
    func afterFill() {
        var plan = ArchivePlan(holdings: ArchiveHoldings(newestCreatedAt: 5000, oldestCreatedAt: 1000, isFilled: true))
        #expect(plan.next() == .newer(since: 5000))
        #expect(text(plan.next()!.query) == "max=200&sort=dateAsc&since=5000")
        plan.took(.newer(since: 5000), page: [game(1, createdAt: 5000), game(2, createdAt: 7000)], fresh: 1)
        #expect(plan.holdings.newestCreatedAt == 7000)
        #expect(plan.next() == nil)
    }

    @Test("A full page of newer games asks again from the new newest, and a page with nothing new ends the pass")
    func newerPages() {
        var plan = ArchivePlan(holdings: ArchiveHoldings(newestCreatedAt: 1000, oldestCreatedAt: 1000, isFilled: true))
        let full = page(200, from: 300_000)
        plan.took(.newer(since: 1000), page: full, fresh: 199)
        #expect(plan.next() == .newer(since: 300_000))
        plan.took(.newer(since: 300_000), page: page(200, from: 300_000), fresh: 0)
        #expect(plan.next() == nil)
    }

    @Test("Games that left the list are asked for by id before anything newer, 300 at a time")
    func endedGames() {
        let ids = Set((0..<301).map { String(format: "e%07d", $0) })
        var plan = ArchivePlan(holdings: ArchiveHoldings(newestCreatedAt: 5000, oldestCreatedAt: 1000, isFilled: true), ended: ids)
        guard case .ended(let first)? = plan.next() else {
            Issue.record("the first step is not the ended games")
            return
        }
        #expect(first.count == 300 && first == first.sorted())
        let step = ArchiveStep.ended(ids: first)
        #expect(step.method == "POST" && step.path(username: "Bobby") == "/api/games/export/_ids")
        #expect(step.query.isEmpty && step.body == first.joined(separator: ","))

        plan.took(step, page: [game(1, createdAt: 400), game(2, createdAt: 300, status: "started")], fresh: 1)
        #expect(plan.stillInProgress == ["g0000002"])
        #expect(plan.holdings.oldestCreatedAt == 400, "a game still in progress does not move the cursor")
        #expect(plan.next() == .ended(ids: ["e0000300"]))
        plan.took(.ended(ids: ["e0000300"]), page: [], fresh: 0)
        #expect(plan.next() == .newer(since: 5000))
    }

    @Test("An account with no games is asked again from the top, not with a since of nothing")
    func emptyAccount() {
        var plan = ArchivePlan(holdings: ArchiveHoldings())
        plan.took(.fill(until: nil), page: [], fresh: 0)
        #expect(plan.holdings.isFilled && plan.next() == .fill(until: nil))
        plan.took(.fill(until: nil), page: [], fresh: 0)
        #expect(plan.next() == nil)
    }

    @Test("No request filters on the server or asks for an opening, an evaluation or an annotation")
    func parameters() {
        let steps: [ArchiveStep] = [.fill(until: nil), .fill(until: 5), .newer(since: 5), .ended(ids: ["a"])]
        let banned: Set<String> = [
            "color", "rated", "analysed", "perfType", "opening", "evals", "accuracy", "literate", "division", "lastFen",
            "ongoing", "finished",
        ]
        for step in steps {
            #expect(banned.isDisjoint(with: step.query.map(\.0)))
            #expect(step.query.isEmpty || step.query.contains { $0 == ("max", "200") })
        }
    }

    @Test("Finished means mate or later: a game created, started or aborted is not kept")
    func finished() {
        #expect(game(1, createdAt: 1, status: "mate").isFinished && game(1, createdAt: 1, status: "noStart").isFinished)
        for status in ["created", "started", "aborted"] { #expect(!game(1, createdAt: 1, status: status).isFinished) }
    }
}

@Suite("Archive sync client")
struct ArchiveClientTests {
    private func signedIn(_ transport: FakeTransport) async throws -> LichessClient {
        let (client, _) = makeClient(transport)
        await transport.reply { _ in .json("account") }
        _ = try await client.account()
        return client
    }

    @Test("A fill page is the account's own export as ndjson, and the player's own handle on a game is never kept")
    func fillPage() async throws {
        let transport = FakeTransport()
        let (anonymous, _) = makeClient(transport)
        await #expect(throws: LichessError.notSignedIn) { try await anonymous.archivePage(.fill(until: nil)) }

        let client = try await signedIn(transport)
        let body = ndjson("archive-page")
        await transport.reply { _ in .text(body) }
        let games = try await client.archivePage(.fill(until: 1_790_000_300_001))
        #expect(games.map(\.id) == ["arch0001", "arch0002", "arch0003"])
        #expect(games[1].winner == nil && games[2].players.black.aiLevel == 3)
        let request = await transport.requests.last!
        #expect(request.httpMethod == "GET" && request.url?.path == "/api/games/user/Bobby")
        #expect(request.url?.query == "max=200&sort=dateDesc&until=1790000300001")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/x-ndjson")
        #expect(request.url?.host == "lichess.org")
        let kept = String(decoding: try JSONEncoder().encode(games), as: UTF8.self)
        #expect(!kept.contains("fullId") && !kept.contains("WxYz"))
    }

    @Test("Ended games go as ids in a plain text body, and what comes back says which are finished")
    func endedPage() async throws {
        let transport = FakeTransport()
        let client = try await signedIn(transport)
        let body = ndjson("archive-ids")
        await transport.reply { _ in .text(body) }
        let step = ArchiveStep.ended(ids: ["arch0007", "arch0008", "arch0009"])
        let games = try await client.archivePage(step)
        let request = await transport.requests.last!
        #expect(request.httpMethod == "POST" && request.url?.absoluteString == "https://lichess.org/api/games/export/_ids")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "text/plain")
        #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "arch0007,arch0008,arch0009")
        #expect(games.filter(\.isFinished).map(\.id) == ["arch0009"])

        var plan = ArchivePlan(holdings: ArchiveHoldings(newestCreatedAt: 9, oldestCreatedAt: 1, isFilled: true), ended: Set(step.ids))
        plan.took(step, page: games, fresh: 1)
        #expect(plan.stillInProgress == ["arch0008"])
    }

    @Test("Two pages asked for at once still go one at a time")
    func oneAtATime() async throws {
        let transport = FakeTransport()
        let client = try await signedIn(transport)
        let body = ndjson("archive-page")
        await transport.reply { _ in .text(body) }
        await transport.gate()
        async let first = client.archivePage(.fill(until: nil))
        async let second = client.archivePage(.newer(since: 5))
        #expect(await eventually { await transport.waitingAtGate == 1 })
        await settle()
        let (held, most) = await (transport.inFlight, transport.maxInFlight)
        #expect(held == 1 && most == 1)
        await transport.releaseAll()
        _ = try await (first, second)
        let peak = await transport.maxInFlight
        #expect(peak == 1)
    }

    @Test("A line that cannot be read is left out and counted, and the rest of the page is kept")
    func badLine() async throws {
        let transport = FakeTransport()
        let client = try await signedIn(transport)
        let body = ndjson("archive-page") + "\n{\"id\":\"torn"
        await transport.reply { _ in .text(body) }
        let page = try await client.archivePageWithLines(.fill(until: nil))
        #expect(page.games.map(\.id) == ["arch0001", "arch0002", "arch0003"])
        #expect(page.lines == 4)
        #expect(await client.unreadableLines == 1)
    }

    @Test("A full page short only by unreadable lines is not taken as the last")
    func shortByUnreadable() {
        var plan = ArchivePlan(holdings: ArchiveHoldings())
        let games = page(ArchivePlan.pageSize - 1, from: 400_000)
        plan.took(.fill(until: nil), page: games, fresh: games.count, lines: ArchivePlan.pageSize)
        #expect(!plan.holdings.isFilled)
        plan.took(.fill(until: nil), page: games, fresh: games.count)
        #expect(plan.holdings.isFilled)
    }
}

extension ArchiveStep {
    fileprivate var ids: [String] {
        if case .ended(let ids) = self { return ids }
        return []
    }
}
