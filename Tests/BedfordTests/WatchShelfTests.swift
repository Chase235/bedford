import AppKit
import FairPlay
import Foundation
import Review
import Rules
import Synchronization
import Testing

@testable import BedfordApp

/// A library of `count` games over four eras, each a short legal game.
private func shelfLibrary(_ count: Int) -> WatchLibrary {
    shelfLibraries.withLock { held in
        if let known = held[count] { return known }
        let made = makeShelfLibrary(count)
        held[count] = made
        return made
    }
}

private let shelfLibraries = Mutex<[Int: WatchLibrary]>([:])

private func makeShelfLibrary(_ count: Int) -> WatchLibrary {
    let years = [1851, 1889, 1907, 1938, 1956, 1972, 1999, 2013, 2024]
    let games = (0..<count).compactMap { index -> WatchGame? in
        let year = years[index % years.count] + index / years.count
        let text = """
        [Event "Event \(index)"]
        [Site "Town \(index)"]
        [Date "\(year).01.01"]
        [White "White\(index), A"]
        [Black "Black\(index), B"]
        [Result "1-0"]

        1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 1-0
        """
        return (try? PGN.parse(text).first).map { WatchGame(id: String(format: "g%03d", index), record: $0) }
    }
    return WatchLibrary(games: games)
}

private func day(_ year: Int, _ month: Int) -> Date {
    var parts = DateComponents()
    parts.year = year
    parts.month = month
    parts.day = 15
    parts.hour = 12
    return Calendar.current.date(from: parts) ?? Date()
}

/// The demo over a library of `count` games, with the calendar date and the kept store a test chooses.
@MainActor
private func shelfModel(
    count: Int = 30, date: Date = day(2026, 11), populated: Bool = false, store: (any KeptStore)? = nil
) async -> AppModel {
    let timing = TestClock()
    var clock = AppClock.following(timing, origin: .now)
    clock.date = { date }
    let made = AppModel.makeDemo(
        timing: timing, clock: clock, settings: MemorySettings(), library: { shelfLibrary(count) }, populated: populated)
    made.model.keptStore = store
    await made.model.start()
    return made.model
}

private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("kept-\(UUID().uuidString)").appendingPathComponent("kept-games.json")
}

@Suite("The month's shelf")
struct WatchShelfPickTests {
    private func games(_ count: Int) -> [(id: String, era: String)] {
        let eras = ["Before 1900", "1900 to 1949", "1950 to 1999", "2000 and later"]
        return (0..<count).map { (String(format: "g%03d", $0), eras[$0 * eras.count / count]) }
    }

    @Test("A month holds twelve distinct games, the same twelve every time it is asked")
    func twelve() {
        let library = games(27)
        let first = WatchShelf.pick(library, year: 2026, month: 11)
        #expect(first.count == 12 && Set(first).count == 12)
        #expect(first == WatchShelf.pick(library, year: 2026, month: 11))
        #expect(first == library.map(\.id).filter(first.contains), "the month keeps the library's order")
    }

    @Test("The next month is different, and no game repeats until the library has been walked through")
    func walksTheLibrary() {
        for count in [27, 150] {
            let library = games(count)
            let whole = count / 12
            for start in 0..<24 {
                var seen: [String] = []
                for step in 0..<whole {
                    let index = 2026 * 12 + start + step
                    seen += WatchShelf.pick(library, year: index / 12, month: index % 12 + 1)
                }
                #expect(Set(seen).count == whole * 12, "\(count) games, from month \(start)")
                let index = 2026 * 12 + start + whole
                seen += WatchShelf.pick(library, year: index / 12, month: index % 12 + 1)
                #expect(Set(seen).count == count, "one more month finishes the walk of \(count)")
            }
        }
    }

    @Test("Every month draws from every era")
    func spreadsAcrossEras() {
        for count in [27, 150] {
            let library = games(count)
            let era = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0.era) })
            for month in 0..<36 {
                let picked = WatchShelf.pick(library, year: 2026 + month / 12, month: month % 12 + 1)
                #expect(Set(picked.compactMap { era[$0] }).count == 4, "\(count) games, month \(month)")
            }
        }
    }

    @Test("A library of twelve or fewer is shown whole, and an empty one gives nothing")
    func small() {
        #expect(WatchShelf.pick(games(12), year: 2026, month: 3) == games(12).map(\.id))
        #expect(WatchShelf.pick([], year: 2026, month: 3).isEmpty)
    }

    @Test("The walk does not depend on the launch: its hash is fixed")
    func stableHash() {
        #expect(WatchShelf.stableHash("") == 0xcbf2_9ce4_8422_2325)
        #expect(WatchShelf.stableHash("a") == 0xaf63_dc4c_8601_ec8c)
    }
}

@MainActor
@Suite("Watch's list as a shelf")
struct WatchShelfRailTests {
    @Test("The Watch page shows This month as one container of twelve, with Find a classic game as its hint")
    func thisMonth() async {
        let model = await shelfModel()
        model.railView = .watch
        model.watchChip = .thisMonth
        guard case .tiles(let items, true, let groups) = RailBuilder.overview(model, now: model.clock.now()) else {
            Issue.record("expected the shelf's tiles")
            return
        }
        #expect(groups.map(\.title) == ["This month"])
        #expect(items.count == 12 && groups.first?.count == 12)
        #expect(items.allSatisfy { $0.opens == .watch && $0.mark == nil && $0.number == nil })
        #expect(groups.first?.hint == "Find a classic game  Shift-Cmd-F")
    }

    @Test("The date comes through the model's clock: the month holds still and the next month differs")
    func monthFromTheClock() async {
        let november = await shelfModel(date: day(2026, 11))
        let again = await shelfModel(date: day(2026, 11))
        let december = await shelfModel(date: day(2026, 12))
        #expect(november.shelf.count == 12)
        #expect(november.shelf == again.shelf)
        #expect(Set(november.shelf).isDisjoint(with: december.shelf))
    }

    @Test("The sidebar lists games whatever page shows, and All games groups a small library by era")
    func eras() async {
        let model = await shelfModel()
        model.railView = .watch
        #expect(RailBuilder.content(model, now: model.clock.now()).tail == nil)
        let small = await shelfModel(count: 2)
        small.railView = .watch
        small.watchChip = .allGames
        guard case .tiles(_, true, let groups) = RailBuilder.overview(small, now: small.clock.now()) else {
            Issue.record("expected the library's tiles")
            return
        }
        #expect(groups.map(\.title) == ["Before 1900"])
    }
}

@MainActor
@Suite("Kept games")
struct KeptGamesTests {
    @Test("Keep this game puts the open Watch game in Kept, and the command then stops keeping it")
    func keepAndStop() async throws {
        let model = await shelfModel()
        #expect(model.command(.keepGame)?.isAvailable == false)
        let first = try #require(model.shelf.first)
        let second = try #require(model.shelf.last)
        #expect(await model.openWatch(id: second) == .opened)
        #expect(model.command(.keepGame)?.title == "Keep this game")
        #expect(model.command(.keepGame)?.shortcut?.display == "Cmd-K")
        await model.run(.keepGame)
        #expect(model.replay?.statusLine == "Kept. It stays at the top of Watch.")
        #expect(model.command(.keepGame)?.title == "Stop keeping this game")
        #expect(await model.openWatch(id: first) == .opened)
        await model.run(.keepGame)
        #expect(model.kept.map(\.id) == [second, first], "kept games stand in the order they were kept")

        model.railView = .watch
        let sections = RailBuilder.sections(model, now: model.clock.now())
        #expect(sections.map(\.title) == ["Kept", "This month"])
        #expect(sections[0].items.map(\.id) == [second, first])
        #expect(sections[0].items.map(\.isActive) == [false, true])
        #expect(sections[1].items.count == 10, "a kept game is listed once")
        let ids = sections.flatMap(\.items).map(\.id)
        #expect(Set(ids).count == ids.count)

        await model.run(.keepGame)
        #expect(model.replay?.statusLine == "No longer kept.")
        #expect(model.kept.map(\.id) == [second])
        #expect(model.command(.keepGame)?.title == "Keep this game")
    }

    @Test("Kept games stay across launches, in a file a test can place")
    func staysAcrossLaunches() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = await shelfModel(store: KeptFile(url: url))
        #expect(await model.openWatch(id: "g007") == .opened)
        await model.run(.keepGame)
        #expect(await model.openWatch(id: "g002") == .opened)
        await model.run(.keepGame)
        #expect(KeptFile(url: url).read().map(\.id) == ["g007", "g002"])

        // Another month, so the kept games do not ride on the shelf.
        let next = await shelfModel(date: day(2027, 4), store: KeptFile(url: url))
        #expect(next.kept.map(\.id) == ["g007", "g002"])
        #expect(next.kept.first?.title == "White7, A v Black7, B")
    }

    @Test("The demo keeps in memory only")
    func demoWritesNothing() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(harness.model.keptStore == nil)
        #expect(await harness.model.openWatch(id: "a-timed") == .opened)
        await harness.model.run(.keepGame)
        #expect(harness.model.kept.map(\.id) == ["a-timed"])
        harness.model.railView = .watch
        #expect(RailBuilder.sections(harness.model, now: harness.now).map(\.title) == ["Kept", "1950 to 1999"])
    }

    @Test("A game opened from a PGN file is kept with its score, and opens again from Kept after the file is gone")
    func keepsAFile() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let text = """
        [Event "Club night"]
        [Site "Brooklyn"]
        [Date "2025.03.02"]
        [White "Reyes, Ana"]
        [Black "Okafor, Ben"]
        [Result "0-1"]

        1. f3 e5 2. g4 Qh4# 0-1
        """
        let model = await shelfModel(store: KeptFile(url: url))
        #expect(await model.openPGN(text: text, name: "club.pgn") == .opened)
        #expect(model.command(.keepGame)?.isAvailable == true)
        await model.run(.keepGame)
        let stored = try #require(KeptFile(url: url).read().first)
        #expect(stored.id == "file:club.pgn")
        #expect(stored.pgn.contains("2. g4 Qh4# 0-1") && stored.pgn.contains("[White \"Reyes, Ana\"]"))

        let next = await shelfModel(store: KeptFile(url: url))
        #expect(next.kept.map(\.id) == ["file:club.pgn"])
        next.railView = .watch
        let item = try #require(RailBuilder.sections(next, now: next.clock.now()).first?.items.first)
        #expect(item.title == "Reyes v Okafor" && item.secondLine == "2025")
        #expect(await next.openWatch(id: "file:club.pgn") == .opened)
        #expect(next.replay?.mode == .watch && next.replay?.plyCount == 4)
        #expect(next.command(.keepGame)?.title == "Stop keeping this game")
    }

    @Test("A game of the player's own, in Review, is not a Watch game and cannot be kept")
    func notOwnGames() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(await harness.model.openReview(of: "df01legl") == .opened)
        #expect(harness.model.command(.keepGame)?.isAvailable == false)
        await harness.model.toggleKeep()
        #expect(harness.model.kept.isEmpty)
    }

    @Test("A file that is missing or is not the kept file reads as nothing kept")
    func badFile() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(KeptFile(url: url).read().isEmpty)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "not json".write(to: url, atomically: true, encoding: .utf8)
        #expect(KeptFile(url: url).read().isEmpty)
        KeptFile(url: url).write([KeptGame(id: "x", pgn: "1. e4 *")])
        #expect(KeptFile(url: url).read() == [KeptGame(id: "x", pgn: "1. e4 *")])
    }
}

@MainActor
@Suite("The shelf under the lock")
struct WatchShelfFairPlayTests {
    @Test("With a game in progress the list shows names, and a kept game, a shelf game and a found game are all refused")
    func closedWhileGamesRun() async throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let quiet = await shelfModel(store: KeptFile(url: url))
        #expect(await quiet.openPGN(text: "[White \"A\"]\n[Black \"B\"]\n[Result \"1-0\"]\n\n1. e4 e5 2. Nf3 1-0\n", name: "x.pgn") == .opened)
        await quiet.run(.keepGame)

        let busy = await shelfModel(populated: true, store: KeptFile(url: url))
        #expect(busy.libraryRefusal != nil)
        busy.railView = .watch
        let sections = RailBuilder.sections(busy, now: busy.clock.now())
        #expect(sections.map(\.title) == ["Kept", "This month"])
        guard case .message(let message) = RailBuilder.overview(busy, now: busy.clock.now()) else {
            Issue.record("the overview drew positions while the lock was closed")
            return
        }
        #expect(message.title == "Closed for now")
        for id in ["file:x.pgn", try #require(busy.shelf.first), "g000"] {
            guard case .refused = await busy.openWatch(id: id) else { Issue.record("\(id) opened"); continue }
        }
        #expect(busy.replay == nil && busy.surface == .overview)
        #expect(busy.command(.copyGame)?.isAvailable == false)
        #expect(busy.command(.keepGame)?.isAvailable == false)
        #expect(busy.gameText == nil)
    }

    @Test("The finder holds names and dates and no position")
    func finderHoldsNoPosition() async {
        let model = await shelfModel(populated: true)
        let entries = model.finderEntries()
        #expect(entries.count == 30)
        let fields = Mirror(reflecting: entries[0]).children.compactMap(\.label)
        #expect(fields == ["id", "title", "detail", "search"])
        #expect(entries[0].title == "White0 v Black0" && entries[0].detail == "1851 · Event 0")
    }
}

@MainActor
@Suite("Copy game")
struct CopyGameTests {
    @Test("A game copies as its name on one line, then numbered moves with the result")
    func immortal() throws {
        let game = try #require(try WatchLibrary.bundled().games.first)
        let record = try game.loadRecord()
        let text = GameText.text(players: RailBuilder.surnames(Library.names(record)), record: record)
        let lines = text.components(separatedBy: "\n")
        #expect(lines.count == 2)
        #expect(lines[0] == "Anderssen v Kieseritzky, London 1851")
        #expect(lines[1].hasPrefix("1. e4 e5 2. f4 exf4 3. Bc4 Qh4+ 4. Kf1 b5"))
        #expect(lines[1].hasSuffix("22. Qf6+ Nxf6 23. Be7# 1-0"))
    }

    @Test("The name takes the event when the place is a web address, the year alone when neither is known, and no stray result")
    func names() throws {
        func record(_ tags: [String: String]) throws -> GameRecord {
            let move = try #require(Position.start.move(san: "e4"))
            return try GameRecord(tags: tags, start: .start, moves: [RecordedMove(move: move, san: "e4")])
        }
        let web = try record(["Site": "https://lichess.org/abcd1234", "Event": "Rated blitz game", "Date": "2026.02.01", "Result": "*"])
        #expect(GameText.text(players: "ana v ben", record: web) == "ana v ben, Rated blitz game 2026\n1. e4")
        let bare = try record(["Date": "2026.11.29", "Result": "1/2-1/2"])
        #expect(GameText.text(players: "ana v ben", record: bare) == "ana v ben, 2026\n1. e4 1/2-1/2")
        #expect(GameText.name(players: "ana v ben", record: try record(["Site": "?"])) == "ana v ben")
    }

    @Test("A game that starts with Black to move numbers its first move with dots")
    func blackFirst() throws {
        let start = position("e4")
        let move = try #require(start.move(san: "e5"))
        let next = try #require(start.applying(move)?.move(san: "Nf3"))
        let record = try GameRecord(
            tags: ["Result": "0-1"], start: start, moves: [RecordedMove(move: move, san: "e5"), RecordedMove(move: next, san: "Nf3")])
        #expect(GameText.moves(record) == "1... e5 2. Nf3 0-1")
    }

    @Test("Copy game puts the text on the pasteboard and the status line says so once")
    func copies() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        var copied: [String] = []
        model.copyText = { copied.append($0) }
        #expect(model.command(.copyGame)?.isAvailable == false)
        #expect(await model.openWatch(id: "a-timed") == .opened)
        #expect(model.command(.copyGame)?.isAvailable == true)
        await model.run(.copyGame)
        #expect(copied == ["Anderssen v Kieseritzky, A match 1851\n1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 1-0"])
        #expect(model.replay?.statusLine == "Copied the game.")
        await model.step(.forward)
        #expect(model.replay?.statusLine == "Move 1 of 3.")

        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.run(.copyGame)
        #expect(copied.count == 2)
        #expect(copied[1].components(separatedBy: "\n").count == 2 && copied[1].contains("\n1. "))
        #expect(model.replay?.statusLine == "Copied the game.")
    }

    @Test("A game in progress has no Copy game: no command, no button and no text")
    func neverInPlay() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        var copied: [String] = []
        model.copyText = { copied.append($0) }
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play != nil })
        #expect(model.command(.copyGame)?.isAvailable == false)
        #expect(!model.paletteEntries().contains { $0.id == .copyGame })
        await model.run(.copyGame)
        await model.copyGame()
        #expect(copied.isEmpty && model.gameText == nil)
        let plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        #expect(plan.mode == .play && !plan.copiesGame)
        let foot = RecordFootView(frame: CGRect(x: 0, y: 0, width: 218, height: 200))
        foot.apply(plan)
        #expect(foot.copyGame.isHidden)
        #expect(!foot.focusStops.contains { $0 === foot.copyGame })
    }

    @Test("The button sits on the foot's first row in Watch, and in Review when it fits, clear of the button beside it, at every sidebar width")
    func button() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        for open in ["watch", "review"] {
            if open == "watch" { #expect(await model.openWatch(id: "b-plain") == .opened) }
            if open == "review" { #expect(await model.openReview(of: "df01legl") == .opened) }
            let plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
            #expect(plan.copiesGame)
            for width in [200.0, 218, 277, 320] {
                let foot = RecordFootView(frame: .zero)
                foot.apply(plan)
                foot.frame = CGRect(x: 0, y: 0, width: width, height: foot.height(forWidth: width))
                foot.layoutSubtreeIfNeeded()
                let beside = open == "watch" ? foot.transportButton : foot.evaluateButton
                if open == "review", foot.copyGame.isHidden {
                    #expect(!foot.focusStops.contains { $0 === foot.copyGame }, "review at \(width)")
                    continue
                }
                #expect(!foot.copyGame.isHidden && foot.copyGame.title == "Copy full notation")
                #expect(!foot.copyGame.frame.intersects(beside.frame), "\(open) at \(width)")
                #expect(foot.copyGame.frame.minX >= 0 && foot.copyGame.frame.maxX <= width, "\(open) at \(width)")
                #expect(foot.copyGame.frame.maxY <= foot.bounds.height)
                #expect(foot.focusStops.contains { $0 === foot.copyGame })
                #expect(foot.copyGame.accessibilityLabel() == "Copy full notation")
            }
        }
    }
}

@MainActor
@Suite("Find a classic game")
struct GameFinderTests {
    private func entries(_ count: Int) -> [GameFinderEntry] {
        (0..<count).map {
            GameFinderEntry(
                id: "g\($0)", title: "White\($0) v Black\($0)", detail: "\(1900 + $0) · Event \($0)",
                search: GameFinderEntry.fold("White\($0), A v Black\($0), B Event \($0) Town \($0) \(1900 + $0)"))
        }
    }

    @Test("Typing filters by player, event or year, and the rows that stay keep the library's order")
    func filters() {
        var list = GameFinderList(entries: entries(30), visibleRows: 8)
        #expect(list.rows.count == 30 && list.visible.count == 8)
        list.query = "white2"
        #expect(list.rows.map(\.id) == ["g2"] + (20...29).map { "g\($0)" })
        list.query = "1907"
        #expect(list.rows.map(\.id) == ["g7"])
        list.query = "EVENT 12"
        #expect(list.rows.map(\.id) == ["g12"])
        list.query = "black3 1903"
        #expect(list.rows.map(\.id) == ["g3"])
        list.query = "zzz"
        #expect(list.rows.isEmpty && list.selected == nil)
        list.query = ""
        #expect(list.rows == list.entries)
    }

    @Test("An accent in a name is found without typing it")
    func folds() {
        let entry = GameFinderEntry(id: "x", title: "Réti v Alekhine", detail: "1925", search: GameFinderEntry.fold("Réti, Richard v Alekhine 1925"))
        var list = GameFinderList(entries: [entry])
        list.query = "reti"
        #expect(list.rows.count == 1)
    }

    @Test("The arrows walk the rows and the window follows the selection")
    func walks() {
        var list = GameFinderList(entries: entries(10), visibleRows: 4)
        list.move(by: -1)
        #expect(list.selection == 9 && list.scrollOffset == 6)
        list.move(by: 1)
        #expect(list.selection == 0 && list.scrollOffset == 0)
    }

    @Test("The command opens the finder over the whole library, and Return opens the selected game through the permit")
    func opens() async throws {
        let model = await shelfModel()
        #expect(model.command(.findFamousGame)?.title == "Find a classic game")
        #expect(model.command(.findFamousGame)?.shortcut?.display == "Shift-Cmd-F")
        let stage = OverlayStillRig.stage(model, ink: OverlayInk(.graphite))
        await model.run(.findFamousGame)
        #expect(await eventually { stage.overlays.presented == .findFamous })
        let card = try #require(stage.overlays.card as? GameFinderCard)
        #expect(card.list.rows.count == 30)
        #expect(card.accessibilityLabel() == "Find a classic game")
        card.type("white17")
        #expect(card.list.rows.map(\.id) == ["g017"])
        let field = try #require(card.openingFocus as? NSTextField)
        #expect(card.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(stage.overlays.presented == nil)
        #expect(await eventually { model.surface == .watch("g017") && model.replay?.mode == .watch })
    }

    @Test("Escape closes the finder and opens nothing")
    func escapes() async throws {
        let model = await shelfModel()
        let stage = OverlayStillRig.stage(model, ink: OverlayInk(.graphite))
        stage.overlays.present(.findFamous)
        let card = try #require(stage.overlays.card as? GameFinderCard)
        let field = try #require(card.openingFocus as? NSTextField)
        #expect(card.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(stage.overlays.presented == nil && model.surface == .overview)
    }

    @Test("With a game in progress the finder still lists names, and Return is refused in words")
    func refusedWhileGamesRun() async throws {
        let model = await shelfModel(populated: true)
        let stage = OverlayStillRig.stage(model, ink: OverlayInk(.graphite))
        stage.overlays.present(.findFamous)
        let card = try #require(stage.overlays.card as? GameFinderCard)
        #expect(card.list.rows.count == 30)
        card.commit()
        #expect(await eventually { model.notice != nil })
        #expect(model.replay == nil && model.surface == .overview)
    }
}
