import AppKit
import Foundation
@testable import Lichess
import Testing

@testable import BedfordApp

private let utc = TimeZone(identifier: "UTC")!

private func game(
    _ id: String, white: String, black: String, winner: PlayerColor?, endedAt: Int64, speed: String = "correspondence",
    status: String = "resign", createdAt: Int64? = nil
) -> FinishedGame {
    func player(_ name: String) -> FinishedPlayer {
        FinishedPlayer(user: .init(id: name.lowercased(), name: name), rating: 1700, ratingDiff: nil, aiLevel: nil)
    }
    return FinishedGame(
        id: id, rated: false, variant: "standard", speed: speed, perf: nil, createdAt: createdAt ?? endedAt - 86_400_000,
        lastMoveAt: endedAt, status: status, source: nil, players: .init(white: player(white), black: player(black)),
        winner: winner, moves: "e4 e5 Nf3", opening: nil, clocks: nil)
}

/// 16 Nov 2026, 12:00 UTC.
private let day: Int64 = 1_794_830_400_000

private func sample() -> [FinishedGame] {
    [
        game("a1", white: "Demo", black: "Marit", winner: .white, endedAt: day),
        game("a2", white: "Okafor", black: "demo", winner: .white, endedAt: day - 3 * 86_400_000, speed: "rapid"),
        game("a3", white: "demo", black: "Marit", winner: nil, endedAt: day - 400 * 86_400_000, status: "draw"),
        game("a4", white: "Whitlock", black: "demo", winner: .black, endedAt: day - 5 * 86_400_000),
    ]
}

private func rows() -> [ArchiveRow] {
    var archive = Archive()
    _ = archive.add(sample(), me: "demo", zone: utc)
    return archive.rows
}

@Suite("Archive rows and search")
struct ArchiveRowTests {
    @Test("A row is the opponent, then the result, the color played, the speed and the date")
    func words() {
        let found = rows()
        #expect(found.map(\.id) == ["a1", "a2", "a4", "a3"], "newest first by the day the game ended")
        #expect(found[0].opponent == "Marit" && found[0].detail == "won · white · correspondence · 16 Nov 2026")
        #expect(found[1].opponent == "Okafor" && found[1].detail == "lost · black · rapid · 13 Nov 2026")
        #expect(found[3].detail == "drew · white · correspondence · 12 Oct 2025")
        #expect(found[2].spoken == "Whitlock, won, black, correspondence, 11 Nov 2026")
    }

    @Test("A row holds no move, no position and no opening")
    func noPosition() {
        let labels = Mirror(reflecting: rows()[0]).children.compactMap(\.label)
        #expect(Set(labels) == ["id", "opponent", "result", "side", "speed", "endedAt", "date", "year"])
        #expect(!rows().contains { $0.detail.contains("e4") || $0.spoken.contains("Nf3") })
    }

    @Test("Games already held, and games not finished, are not added")
    func adding() {
        var archive = Archive()
        #expect(archive.add(sample(), me: "demo", zone: utc).count == 4)
        let again = sample() + [
            game("a5", white: "demo", black: "Fenwick", winner: nil, endedAt: day, status: "aborted"),
            game("a6", white: "demo", black: "Vasquez", winner: nil, endedAt: day, status: "started"),
            game("a7", white: "demo", black: "Vasquez", winner: .black, endedAt: day + 1000),
        ]
        #expect(archive.add(again, me: "demo", zone: utc).map(\.id) == ["a7"])
        #expect(archive.rows.first?.id == "a7" && archive.rows.count == 5)
    }

    @Test("Typing a name filters by opponent, and won, lost, drew, white and black filter by result and color")
    func query() {
        let all = rows()
        func ids(_ text: String) -> [String] { all.filter { ArchiveQuery(text).matches($0) }.map(\.id) }
        #expect(ids("") == ["a1", "a2", "a4", "a3"])
        #expect(ids("mar") == ["a1", "a3"] && ids("MARIT") == ["a1", "a3"])
        #expect(ids("won") == ["a1", "a4"] && ids("lost") == ["a2"] && ids("drew") == ["a3"])
        #expect(ids("white") == ["a1", "a3"] && ids("black") == ["a2", "a4"])
        #expect(ids("marit drew") == ["a3"] && ids("won black") == ["a4"] && ids("Won,  White") == ["a1"])
        #expect(ids("2025") == ["a3"] && ids("2026 marit") == ["a1"])
        #expect(ids("whit") == ["a4"], "part of a word is a name, not a color")
        #expect(ids("nobody").isEmpty && ids("marit lost").isEmpty)
    }

    @Test("The selection stays inside the list, the window follows it, and new games keep the selected one")
    func list() {
        let many = (0..<20).map { game("g\($0)", white: "demo", black: "P\($0)", winner: .white, endedAt: day - Int64($0) * 1000) }
        var archive = Archive()
        _ = archive.add(many, me: "demo", zone: utc)
        var list = ArchiveList(rows: archive.rows, visibleRows: 8)
        list.move(by: -1)
        #expect(list.selection == 0)
        list.move(by: 9)
        #expect(list.selection == 9 && list.scrollOffset == 2 && list.visible.count == 8)
        list.move(by: 100)
        #expect(list.selected?.id == "g19" && list.scrollOffset == 12)
        list.scroll(by: -100)
        #expect(list.scrollOffset == 0 && list.selection == 7)

        _ = archive.add([game("new", white: "demo", black: "Late", winner: .white, endedAt: day + 5000)], me: "demo", zone: utc)
        list.replace(archive.rows)
        #expect(list.selected?.id == "g7" && list.selection == 8 && list.rows.count == 21)
        list.query = "late"
        #expect(list.rows.map(\.id) == ["new"] && list.selection == 0)
    }
}

@Suite("Archive store")
struct ArchiveStoreTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("bedford-archive-\(UUID().uuidString)")
    }

    @Test("The file keeps games and the last state, one file per account, and reads them back")
    func roundTrip() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ArchiveFile(folder: folder)
        #expect(try await store.load(account: "Demo") == ArchiveRecord())

        let games = sample()
        let first = ArchiveState(holdings: ArchiveHoldings(newestCreatedAt: 9, oldestCreatedAt: 5, isFilled: false), watching: ["w1"])
        let second = ArchiveState(holdings: ArchiveHoldings(newestCreatedAt: 9, oldestCreatedAt: 1, isFilled: true), watching: ["w2"])
        try await store.append(Array(games[0..<2]), state: first, account: "Demo")
        try await store.append(Array(games[2..<4]), state: second, account: "demo")
        try await store.append([games[0]], state: second, account: "demo")

        let record = try await ArchiveFile(folder: folder).load(account: "DEMO")
        #expect(record.games == games && record.state == second)
        #expect(try await store.load(account: "other") == ArchiveRecord())
        #expect(await store.url(account: "../Bad Name").lastPathComponent == "badname.ndjson")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("demo.ndjson").path))
    }

    @Test("Cut the file at any byte and it still reads: whole games, and never a state ahead of them")
    func cutAnywhere() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ArchiveFile(folder: folder)
        let games = sample()
        let early = ArchiveState(holdings: ArchiveHoldings(isFilled: false))
        let late = ArchiveState(holdings: ArchiveHoldings(isFilled: true))
        try await store.append(Array(games[0..<2]), state: early, account: "demo")
        let url = await store.url(account: "demo")
        let firstChunk = try Data(contentsOf: url).count
        try await store.append(Array(games[2..<4]), state: late, account: "demo")
        let whole = try Data(contentsOf: url)

        for length in 0...whole.count {
            try whole.prefix(length).write(to: url)
            let record = try await store.load(account: "demo")
            #expect(record.games == Array(games.prefix(record.games.count)))
            if record.state.holdings.isFilled { #expect(record.games.count == 4) }
            if length >= firstChunk { #expect(record.games.count >= 2) }
        }
    }
}

@MainActor
@Suite("Archive in the app")
struct ArchiveAppTests {
    private static let export = "GET /api/games/user/demo"
    private static let byIDs = "POST /api/games/export/_ids"

    private func launch(populated: Bool, store: MemoryArchiveStore? = MemoryArchiveStore()) async -> Harness {
        let harness = Harness.make(populated: populated)
        harness.model.archive.store = store
        harness.model.archive.zone = utc
        await harness.model.start()
        await harness.model.archive.task?.value
        return harness
    }

    @Test("With no store the archive is off: no request, no command")
    func off() async throws {
        let harness = await launch(populated: true, store: nil)
        #expect(harness.model.archive.task == nil && harness.model.archive.rows.isEmpty)
        #expect(harness.transport.count(of: Self.export) == 1, "only the Finished group's read")
        #expect(harness.model.command(.findGame)?.isAvailable == false)
    }

    @Test("After launch the demo's recorded games fill the archive, and a second launch asks only for newer games")
    func fillThenNewer() async throws {
        let store = MemoryArchiveStore()
        let harness = await launch(populated: true, store: store)
        let model = harness.model
        #expect(model.archive.rows.count == 23)
        #expect(model.archive.rows.first?.id == "df01legl" && model.archive.rows.last?.id == "da14lind")
        #expect(!model.archive.rows.contains { $0.id == "df10abor" }, "an aborted game is not kept")
        #expect(model.archive.contents.state.holdings.isFilled)
        #expect(model.archive.contents.state.watching.count == 8, "the games in progress are watched for their end")
        #expect(harness.transport.count(of: Self.export) == 3, "the Finished group, one fill page, one look for newer")
        #expect(harness.transport.count(of: Self.byIDs) == 0)
        #expect(try await store.load(account: "demo").games.count == 23)

        model.setWindowVisible(true)
        harness.clock.advance(by: .seconds(3600))
        await settle()
        #expect(harness.transport.count(of: Self.export) == 3, "time passing asks for nothing")

        let again = await launch(populated: true, store: store)
        #expect(again.model.archive.rows.count == 23)
        #expect(again.transport.count(of: Self.export) == 2, "the Finished group and one look for newer")
        #expect(store.appendCount == 3)
    }

    @Test("A game that ends is fetched by its id and joins the archive")
    func gameEnds() async throws {
        let harness = await launch(populated: true)
        let model = harness.model
        #expect(await model.openGame(id: "dm0rapid"))
        #expect(await eventually { model.play != nil })
        await model.perform(.resign)
        #expect(await eventually { model.archive.rows.first?.id == "dm0rapid" })
        await model.archive.task?.value
        #expect(model.archive.rows.count == 24 && model.archive.rows.first?.result == .lost)
        #expect(harness.transport.count(of: Self.byIDs) == 1)
        #expect(!model.archive.contents.state.watching.contains("dm0rapid") && model.archive.ended.isEmpty)
    }

    @Test("The rows show while a game is in progress, and opening one is refused by the lock")
    func refusedInPlay() async throws {
        let harness = await launch(populated: true)
        let model = harness.model
        #expect(model.gamesNeedingMove > 0 && model.archive.rows.count == 23)
        let outcome = await model.openArchived("da01mari")
        #expect(outcome == .refused(Words.refusal(.realTimeInProgress, closing: "Review")))
        #expect(model.surface == .overview && model.replay == nil)
        #expect(model.notice == Words.refusal(.realTimeInProgress, closing: "Review"))
    }

    @Test("With nothing in progress an archived game opens in Review at its last move, from the side played")
    func opens() async throws {
        let harness = await launch(populated: false)
        let model = harness.model
        #expect(await model.openArchived("da01mari") == .opened)
        #expect(model.surface == .review("da01mari"))
        let state = try #require(model.replay)
        #expect(state.plyCount == 14 && state.ply == 14 && state.mode == .review)
        #expect(state.bottom.side == .black && state.board.orientation == .black)
        #expect(await model.openArchived("nothere") == .refused("This game could not be read, so it cannot be reviewed."))

        await harness.transport.world.newSeekGame(realTime: false, side: .white)
        #expect(await eventually { model.replay == nil }, "a game that starts closes the archived review too")
    }

    @Test("Find a game opens the card, typing filters it, and Return opens the selected game through the lock")
    func card() async throws {
        let harness = await launch(populated: false)
        let model = harness.model
        #expect(model.command(.findGame)?.shortcut?.display == "Cmd-F" && model.command(.findGame)?.title == "Find a game")
        let stage = OverlayStillRig.stage(model, ink: OverlayInk(.graphite))
        await model.run(.findGame)
        #expect(await eventually { stage.overlays.presented == .archive })
        let card = try #require(stage.overlays.card as? ArchiveCard)
        let field = try #require(card.openingFocus as? NSTextField)
        #expect(card.accessibilityLabel() == "Find a game" && field.accessibilityLabel() == "Search finished games")
        #expect(card.countWords == "23 games" && card.list.visible.count == ArchiveCard.rowsThatFit(stage.overlays.bounds.height))
        #expect(ArchiveCard.rowsThatFit(944) == 8 && ArchiveCard.rowsThatFit(480) == 6 && ArchiveCard.rowsThatFit(100) == 1)
        #expect(card.frame.maxY <= stage.overlays.bounds.maxY, "the card stays inside the window")
        #expect((card.accessibilityValue() as? String) == "Quillon, won, white, correspondence, 16 Nov 2026. 1 of 23")

        card.type("marit")
        #expect(card.list.rows.map(\.id) == ["da01mari", "da07mari", "da11mari"] && card.countWords == "3 of 23")
        card.type("marit drew")
        #expect(card.list.rows.map(\.id) == ["da07mari"])
        card.type("nobody")
        #expect((card.accessibilityValue() as? String) == "No games match. Clear the field to see them all.")
        card.type("marit")
        #expect(card.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:))))
        #expect(card.list.selected?.id == "da07mari")
        #expect(card.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(stage.overlays.presented == nil)
        #expect(await eventually { model.surface == .review("da07mari") })
    }

    @Test("Escape closes the card and opens nothing, and the menus hold the command")
    func escapeAndMenu() async throws {
        let harness = await launch(populated: true)
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.archive)
        let card = try #require(stage.overlays.card as? ArchiveCard)
        let field = try #require(card.openingFocus as? NSTextField)
        #expect(card.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(stage.overlays.presented == nil && harness.model.surface == .overview)

        let rig = await StageRig()
        rig.model.archive.store = MemoryArchiveStore()
        let menu = StageMenu(stage: rig.stage)
        menu.install()
        let item = try #require(menu.item(for: .findGame))
        #expect(item.keyEquivalent == "f" && item.keyEquivalentModifierMask == [.command])
        #expect(menu.validateMenuItem(item))
    }
}
