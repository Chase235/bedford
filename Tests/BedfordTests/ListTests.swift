import FairPlay
import Foundation
import Lichess
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("The list of games")
struct ListTests {
    /// Started, and settled: the challenge the demo holds has joined the list.
    private func started(_ harness: Harness, challenge: Bool = true) async -> Harness {
        await harness.model.start()
        if challenge { _ = await eventually { harness.model.rows.contains { $0.kind == .challenge } } }
        return harness
    }

    private func ids(_ harness: Harness) -> [String] { harness.model.rows.map(\.id) }

    @Test("Launch fills the rail in groups, in the server's urgency order")
    func launchOrder() async throws {
        let harness = await started(.make())
        let model = harness.model
        #expect(model.session == .signedIn(name: "demo"))
        #expect(model.accountLabel == "Demo")
        let games = model.rows.filter { $0.kind == .game }
        #expect(games.map(\.id) == ["dm0rapid", "dm1lowtm", "dm2danve", "dm3okafo", "dm7ishid", "dm4lindq", "dm5vasqu", "dm6oriel"])
        #expect(model.rows.filter { $0.kind == .finished }.count == 10)
        let yourMove = games.filter { $0.group == .yourMove }.map(\.id)
        #expect(yourMove == ["dm0rapid", "dm1lowtm", "dm2danve", "dm3okafo"])
        #expect(games.filter { $0.group == .waiting }.count == 4)
    }

    @Test("A read changes marks in place and never moves a row")
    func readNeverMoves() async throws {
        let harness = await started(.make())
        let model = harness.model
        let before = ids(harness)
        #expect(model.rows.first { $0.id == "dm2danve" }?.mark == .ring)

        _ = await harness.transport.world.move(id: "dm2danve", uci: "d3d4")
        await model.readList(.focus)

        #expect(ids(harness) == before)
        let row = try #require(model.rows.first { $0.id == "dm2danve" })
        #expect(row.mark == .smallDot)
        #expect(row.words == "their move")
        #expect(row.group == .yourMove)
    }

    @Test("A read leaves the order alone when a new game appears, and an ended game moves to Finished at once")
    func readKeepsOrderAcrossChanges() async throws {
        let harness = await started(.make())
        let model = harness.model
        _ = await eventually { model.rows.contains { $0.kind == .challenge } }
        let before = ids(harness)
        _ = await harness.transport.world.resign(id: "dm4lindq")
        await model.readList(.timer)
        let row = try #require(model.rows.first { $0.id == "dm4lindq" })
        #expect(row.mark == .dash)
        #expect(row.group == .finished)
        #expect(ids(harness).filter { $0 != "dm4lindq" } == before.filter { $0 != "dm4lindq" })
    }

    @Test("A result is the server's action on the player's game, so its row moves to the head of Finished at once")
    func endedMovesToFinished() async throws {
        let harness = await started(.make())
        let model = harness.model
        let finishedBefore = model.rows.filter { $0.group == .finished }.map(\.id)
        let event = try json(LichessEvent.self, """
        {"type":"gameFinish","game":{"fullId":"dm4lindq0000","gameId":"dm4lindq","color":"white","status":{"id":31,"name":"resign"},"winner":"white","source":"friend","variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":true,"opponent":{"id":"lindq","username":"Lindq","rating":1500},"isMyTurn":false,"compat":{"bot":false,"board":true}}}
        """)
        await model.handle(event)
        let finished = model.rows.filter { $0.group == .finished }.map(\.id)
        #expect(finished.first == "dm4lindq")
        #expect(Array(finished.dropFirst()) == finishedBefore)
        #expect(model.rows.first { $0.id == "dm4lindq" }?.mark == .dash)
        #expect(!model.rows.filter { $0.group == .yourMove || $0.group == .waiting }.map(\.id).contains("dm4lindq"))
    }

    @Test("Launch and the refresh command rebuild the order")
    func refreshRebuilds() async throws {
        let harness = await started(.make())
        let model = harness.model
        _ = await harness.transport.world.move(id: "dm2danve", uci: "d3d4")
        await model.readList(.focus)
        let held = ids(harness)
        await model.refresh()
        let rebuilt = ids(harness)
        #expect(rebuilt != held)
        let row = try #require(model.rows.first { $0.id == "dm2danve" })
        #expect(row.group == .waiting)
        let yourMove = model.rows.filter { $0.group == .yourMove }.map(\.id)
        #expect(yourMove == ["dm0rapid", "dm1lowtm", "dm3okafo"])
    }

    @Test("Sending a move rebuilds the order")
    func sendingRebuilds() async throws {
        let harness = await started(.make())
        let model = harness.model
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play?.board.movableSide == .white })
        await model.readList(.focus)
        let held = ids(harness)
        let play = try #require(model.play)
        let legal = try #require(play.board.position.legalMoves().first { $0.uci == "f1e2" })
        await model.place(legal)
        #expect(await eventually { model.play?.statusLine.hasPrefix("Be2 placed") == true })
        #expect(ids(harness) == held)
        await model.perform(.send)
        #expect(await eventually { model.rows.first { $0.id == "dm1lowtm" }?.group == .waiting })
        #expect(ids(harness) != held)
    }

    @Test("A new game joins the end of its group, and a challenge joins the end of the challenges")
    func joinsTheEnd() async throws {
        let harness = await started(.make())
        let model = harness.model
        _ = await eventually { model.rows.contains { $0.kind == .challenge } }
        let first = try json(LichessEvent.self, """
        {"type":"gameStart","game":{"fullId":"newgame00001","gameId":"newgame0","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"friend","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
        """)
        await model.handle(first)
        let yours = model.rows.filter { $0.group == .yourMove }.map(\.id)
        #expect(yours.last == "newgame0")
        #expect(yours.count == 5)
        let rowsBefore = ids(harness)

        let challenge = try json(LichessEvent.self, """
        {"type":"challenge","challenge":{"id":"chal0002","url":"https://lichess.org/chal0002","status":"created","challenger":{"name":"Kit","id":"kit","rating":1600},"destUser":{"name":"demo","id":"demo","rating":1700},"variant":{"key":"standard","name":"Standard","short":"Std"},"rated":false,"speed":"correspondence","timeControl":{"type":"correspondence","daysPerTurn":2},"color":"random","perf":{"icon":"","name":"Correspondence"},"direction":"in"},"compat":{"bot":false,"board":true}}
        """)
        await model.handle(challenge)
        let challenges = model.rows.filter { $0.group == .challenges }.map(\.id)
        #expect(challenges == [DemoData.challengeID, "chal0002"])
        #expect(ids(harness).filter { $0 != "chal0002" } == rowsBefore)
        #expect(model.rows.first { $0.id == "chal0002" }?.canAnswer == true)
    }

    @Test("A game that starts or finishes changes the list at once, and the lock hears of it")
    func eventsAtOnce() async throws {
        let harness = await started(.make(populated: false), challenge: false)
        let model = harness.model
        #expect(model.rows.filter { $0.kind == .game }.isEmpty)
        let start = try json(LichessEvent.self, """
        {"type":"gameStart","game":{"fullId":"ev0000000001","gameId":"ev000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"black","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":false,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
        """)
        await model.handle(start)
        #expect(model.rows.first { $0.id == "ev000000" }?.group == .waiting)
        guard case .known(let games, _)? = model.lastLockUpdate?.knowledge else { Issue.record("no list told"); return }
        #expect(games.map(\.id) == ["ev000000"])

        let finish = try json(LichessEvent.self, """
        {"type":"gameFinish","game":{"fullId":"ev0000000001","gameId":"ev000000","status":{"id":30,"name":"mate"},"winner":"black"}}
        """)
        await model.handle(finish)
        let row = try #require(model.rows.first { $0.id == "ev000000" })
        #expect(row.mark == .dash)
        #expect(row.words == "0-1 · mate")
        guard case .known(let after, _)? = model.lastLockUpdate?.knowledge else { Issue.record("no list told"); return }
        #expect(after.isEmpty)
    }
}

@MainActor
@Suite("States of the rail")
struct RailStateTests {
    @Test("Signed out: no games, the sign-in action, and Watch still works")
    func signedOut() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        let model = harness.model
        #expect(model.session == .signedOut(notice: nil))
        #expect(model.rows.isEmpty)
        #expect(model.command(.signIn)?.isAvailable == true)
        #expect(model.command(.readList)?.isAvailable == false)
        #expect(model.accountLabel == nil)
        #expect(harness.reads() == 0)
        guard case .signedOut? = model.lastLockUpdate?.knowledge else { Issue.record("the lock was not told"); return }
        #expect(await model.openWatch(id: "a-timed") == .opened)
    }

    @Test("No games: one line's worth of nothing, and a rail that is not an error")
    func noGames() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(harness.model.rows.filter { $0.kind != .finished }.isEmpty)
        #expect(harness.model.isSignedIn)
        #expect(harness.model.gamesNeedingMove == 0)
    }

    @Test("A seek waiting to pair is a row in the Seeking group with the small dim dot")
    func seeking() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        var form = harness.model.makeNewGameForm()
        form.kind = .correspondence
        form.days = 5
        #expect(await harness.model.startNewGame(form) == .started)
        let row = try #require(harness.model.rows.first { $0.group == .seeking })
        #expect(row.mark == .smallDot)
        #expect(row.kind == .seek)
        #expect(row.words.contains("5 days per move"))
    }

    @Test("An incoming challenge is a row at the top that can be answered")
    func incomingChallenge() async throws {
        let harness = Harness.make()
        await harness.model.start()
        #expect(await eventually { harness.model.rows.first?.kind == .challenge })
        let row = try #require(harness.model.rows.first)
        #expect(row.canAnswer)
        #expect(row.opponent == "Maren")
        await harness.model.declineChallenge(id: row.id)
        #expect(!harness.model.rows.contains { $0.kind == .challenge })
    }

    @Test("A game Bedford cannot play is dimmed and says to open it on lichess.org")
    func unplayable() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let row = try #require(harness.model.rows.first { $0.id == "dm7ishid" })
        #expect(!row.isPlayable)
        #expect(row.secondLine(at: harness.now) == "Open on lichess.org")
        #expect(await harness.model.openGame(id: "dm7ishid") == false)
        #expect(harness.model.surface == .overview)
    }

    @Test("Fifty rows: the list says so, and the lock is told the list was cut")
    func fifty() async throws {
        let harness = Harness.make(fillers: 42)
        await harness.model.start()
        let model = harness.model
        #expect(model.list.count == 50)
        #expect(model.listStatus.isTruncated)
        #expect(model.listStatus.limitNote == "Lichess returns fifty games at most, so some of yours may not show.")
        guard case .known(let games, let truncated)? = model.lastLockUpdate?.knowledge else { Issue.record("no list told"); return }
        #expect(games.count == 50)
        #expect(truncated)
        let record = try #require(try? PGN.parse("1. e4 *").first)
        #expect(await harness.lock.viewingPermit(for: record, at: harness.now).isFailure(.truncatedList))
    }

    @Test("Stale or failed: the foot says when the list was last read")
    func stale() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let model = harness.model
        #expect(model.footLine(at: harness.now) == "List read just now")
        harness.clock.advance(by: .seconds(7 * 60))
        #expect(model.footLine(at: harness.now) == "List read 7 minutes ago. Cmd-R reads it again.")

        harness.transport.setOffline(true)
        await model.readList(.refresh)
        #expect(model.listStatus.failure != nil)
        #expect(model.footLine(at: harness.now) == "Could not read the list. Last read 7 minutes ago. Cmd-R tries again.")
        guard case .unknown? = model.lastLockUpdate?.knowledge else { Issue.record("the lock was not told"); return }

        harness.transport.setOffline(false)
        await model.refresh()
        #expect(model.listStatus.failure == nil)
        #expect(model.footLine(at: harness.now) == "List read just now")
    }
}

extension Result where Success == ViewingPermit, Failure == Refusal {
    func isFailure(_ refusal: Refusal) -> Bool {
        if case .failure(let found) = self { return found == refusal }
        return false
    }
}

@MainActor
@Suite("The read timer")
struct TimerTests {
    @Test("One timer exists only while the window is visible, and reads every five minutes")
    func timer() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(!model.isListTimerRunning)

        model.setWindowVisible(true)
        #expect(model.isListTimerRunning)
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(300)) })
        let first = harness.reads()
        harness.clock.advance(by: .seconds(299))
        await settle()
        #expect(harness.reads() == first)
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { harness.reads() == first + 1 })

        model.setWindowVisible(false)
        #expect(!model.isListTimerRunning)
        harness.clock.advance(by: .seconds(900))
        await settle()
        #expect(harness.reads() == first + 1)

        model.setWindowVisible(true)
        #expect(model.isListTimerRunning)
        model.setWindowVisible(true)
        #expect(model.isListTimerRunning)
    }

    @Test("Focus and the refresh command read at once, and a focus right after a read is skipped")
    func focusAndRefresh() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let first = harness.reads()
        await model.windowDidBecomeKey()
        #expect(harness.reads() == first)
        harness.clock.advance(by: .seconds(20))
        await model.windowDidBecomeKey()
        #expect(harness.reads() == first + 1)
        await model.refresh()
        #expect(harness.reads() == first + 2)
    }
}
