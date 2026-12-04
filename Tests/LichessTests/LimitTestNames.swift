import Foundation
import Lichess
import Testing

@Suite("Lichess limits")
struct LimitTestNames {
    @Test("Two calls issued together reach the wire one after the other")
    func oneRequestAtATime() async {
        let transport = FakeTransport()
        await transport.gate()
        let queue = RequestQueue(transport: transport, clock: TestClock())
        let first = Task { try await queue.send(get("/a")) }
        #expect(await eventually { await transport.waitingAtGate == 1 })
        let second = Task { try await queue.send(get("/b")) }
        await settle()
        #expect(await transport.paths == ["GET /a"])
        await transport.releaseAll()
        _ = try? await first.value
        _ = try? await second.value
        #expect(await transport.paths == ["GET /a", "GET /b"])
        #expect(await transport.maxInFlight == 1)
    }

    @Test("A recorded 429 holds every queued request for the full wait")
    func hold429() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let queue = RequestQueue(transport: transport, clock: clock)
        await transport.reply { $0.url!.path == "/first" ? .text("{\"error\":\"Too many requests\"}", status: 429) : .ok }

        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await queue.send(get("/first")) }
        let hold = try #require(await queue.currentHold)
        #expect(hold.wait == .seconds(60))
        #expect(!hold.reason.isEmpty)

        let waiting = (0..<3).map { index in Task { try await queue.send(get("/later\(index)")) } }
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(59))
        await settle()
        #expect(await transport.paths == ["GET /first"])

        clock.advance(by: .seconds(1))
        for task in waiting { _ = try await task.value }
        #expect(await transport.paths.count == 4)
        #expect(await queue.currentHold == nil)
    }

    @Test("A second 429 in a row doubles the wait up to 10 minutes")
    func holdDoubles() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let queue = RequestQueue(transport: transport, clock: clock)
        await transport.reply { _ in .text("{}", status: 429) }

        var waits: [Duration] = []
        for _ in 0..<6 {
            do { _ = try await queue.send(get("/x")) } catch LichessError.rateLimited(let wait) { waits.append(wait) }
            let hold = try #require(await queue.currentHold)
            #expect(await eventually { clock.sleeperCount == 1 })
            clock.advance(by: hold.wait)
            #expect(await eventually { await queue.currentHold == nil })
        }
        #expect(waits == [60, 120, 240, 480, 600, 600].map { Duration.seconds($0) })

        await transport.reply { _ in .ok }
        _ = try await queue.send(get("/x"))
        await transport.reply { _ in .text("{}", status: 429) }
        await #expect(throws: LichessError.rateLimited(retryAfter: .seconds(60))) { try await queue.send(get("/x")) }
    }

    @Test("A move queued during a hold goes first when the hold ends")
    func moveJumpsTheLine() async throws {
        let transport = FakeTransport()
        let clock = TestClock()
        let queue = RequestQueue(transport: transport, clock: clock)
        await transport.reply { $0.url!.path == "/first" ? .text("{}", status: 429) : .ok }
        _ = try? await queue.send(get("/first"))

        let list = Task { try await queue.send(get("/list")) }
        #expect(await eventually { await queue.currentHold != nil })
        await settle()
        let evaluation = Task { try await queue.send(get("/eval")) }
        await settle()
        let move = Task { try await queue.send(get("/move"), priority: .move) }
        await settle()
        clock.advance(by: .seconds(60))
        for task in [list, evaluation, move] { _ = try await task.value }
        #expect(await transport.paths == ["GET /first", "GET /move", "GET /list", "GET /eval"])
    }

    @Test("A move waits for the request in flight and goes ahead of the ones waiting")
    func moveNeverPassesInFlight() async throws {
        let transport = FakeTransport()
        await transport.gate()
        let queue = RequestQueue(transport: transport, clock: TestClock())
        let running = Task { try await queue.send(get("/running")) }
        #expect(await eventually { await transport.waitingAtGate == 1 })
        let queued = Task { try await queue.send(get("/queued")) }
        await settle()
        let move = Task { try await queue.send(get("/move"), priority: .move) }
        await settle()
        await transport.releaseAll()
        for task in [running, queued, move] { _ = try await task.value }
        #expect(await transport.paths == ["GET /running", "GET /move", "GET /queued"])
    }

    @Test("Opening a second event stream is a programming error that the test suite catches")
    func oneEventStream() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in Reply(status: 200) }
        let (client, _) = makeClient(transport)

        let first = await client.events()
        #expect(await eventually { await transport.openedStreams == 1 })
        let second = await client.events()
        await #expect(throws: LichessError.eventStreamAlreadyOpen) {
            for try await _ in second {}
        }
        #expect(await transport.openedStreams == 1)

        await transport.handle(0).finish()
        for try await _ in first {}
        #expect(await eventually { await !client.isEventStreamOpen })
        let third = await client.events()
        #expect(await eventually { await transport.openedStreams == 2 })
        withExtendedLifetime(third) {}
    }

    @Test("A stream with no line for 15 seconds is dead and reopens at once, then waits 1, 2, 4 seconds up to 30")
    func deadStreamReopens() async throws {
        let clock = TestClock()
        let opens = Counter()
        let stream: AsyncThrowingStream<String, Error> = StreamLiveness.reopening(clock: clock) {
            await opens.bump()
            return StreamLiveness.watch(AsyncThrowingStream { _ in }, clock: clock)
        }
        let reader = Task { for try await _ in stream {} }
        defer { reader.cancel() }

        #expect(await eventually { await opens.count == 1 })
        clock.advance(by: .seconds(15))
        #expect(await eventually { await opens.count == 2 })

        clock.advance(by: .seconds(15))
        #expect(await eventually { clock.pendingDeadlines.contains(.seconds(1)) })
        #expect(await opens.count == 2)
        clock.advance(by: .seconds(1))
        #expect(await eventually { await opens.count == 3 })

        clock.advance(by: .seconds(15))
        #expect(await eventually { clock.pendingDeadlines.contains(.seconds(2)) })
        clock.advance(by: .seconds(2))
        #expect(await eventually { await opens.count == 4 })
    }

    @Test("The authorize URL asks for board:play and nothing else")
    func scopeIsAsserted() throws {
        let config = LichessConfig()
        let url = PKCE.authorizeURL(config: config, challenge: "c", state: "s")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let scopes = items.filter { $0.name == "scope" }
        #expect(scopes.count == 1)
        #expect(scopes.first?.value == "board:play")
        #expect(config.scope == "board:play")
        #expect(url.absoluteString.contains("challenge:") == false)
    }

    @Test("The form refuses a game at 200 in words")
    func twoHundredGames() {
        #expect(NewGameLimits.refusal(gamesInProgress: 199) == nil)
        let refusal = NewGameLimits.refusal(gamesInProgress: 200)
        #expect(refusal?.contains("200 games") == true)
        #expect(NewGameLimits.refusal(gamesInProgress: 201) != nil)
    }

    @Test("With five seeks opened in a session, the form says so before the sixth is sent")
    func fiveSeeks() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .json("seek-receipt") }
        let (client, _) = makeClient(transport)
        for opened in 0..<5 {
            #expect(await client.seekNotice() == nil, "after \(opened)")
            _ = try await client.seekCorrespondence(days: 3, rated: false, color: .random)
        }
        #expect(await client.seeksOpened == 5)
        #expect(await client.seekNotice()?.contains("five seeks") == true)
        #expect(await transport.requests.count == 5)
    }
}

actor Counter {
    private(set) var count = 0
    func bump() { count += 1 }
}
