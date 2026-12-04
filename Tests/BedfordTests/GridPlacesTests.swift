import AppKit
import Review
import Foundation
import QuartzCore
import Testing

@testable import BedfordApp

private let puzzleRows = """
    PuzzleId,FEN,Moves,Rating,RatingDeviation,Themes
    00008,r6k/pp2r2p/4Rp1Q/3p4/8/1N1P2R1/PqP2bPP/7K b - - 0 24,f2g3 e6e7 b2b1 b3c1 b1c1 h6c1,1819,77,crushing hangingPiece long middlegame
    0000H,r4rk1/pp3ppp/8/2bqp2b/3N4/P2Bn2P/1PPN1P2/R1BQ1RK1 w - - 1 15,d1h5 d5g2,1032,78,mate mateIn1 middlegame oneMove
    """

@MainActor
@Suite("The three places, tiles that read as clickable, and the overview's messages", .serialized)
struct GridPlacesTests {
    private func overviewPanel(_ model: AppModel, size: CGFloat = 801) -> OverviewPanel {
        let panel = OverviewPanel(model: model)
        panel.place(in: CGRect(x: 0, y: 0, width: size, height: size))
        panel.layout()
        return panel
    }

    // The places

    @Test("Show Games, Show Watch and Show Puzzles are commands with free keys, always available")
    func commands() async {
        let model = Harness.make().model
        await model.start()
        let all = model.commands
        let places: [(CommandID, String, String)] = [
            (.showGames, "Show Games", "Option-Cmd-1"), (.showWatch, "Show Watch", "Option-Cmd-2"),
            (.showPuzzles, "Show Puzzles", "Option-Cmd-3"),
        ]
        for (id, title, key) in places {
            let command = all.first { $0.id == id }
            #expect(command?.title == title)
            #expect(command?.shortcut?.display == key)
            #expect(command?.isAvailable == true)
            #expect(all.filter { $0.shortcut == command?.shortcut }.count == 1, "\(id) shares its key")
        }
    }

    @Test("A place's key stands in the View menu and nowhere else in the menus")
    func menu() async {
        let rig = await StageRig()
        let menu = StageMenu(stage: rig.stage)
        for id in [CommandID.showGames, .showWatch, .showPuzzles] {
            let item = menu.item(for: id)
            #expect(item != nil)
            #expect(item?.menu?.title == "View")
        }
    }

    @Test("A route shows its page and closes any board; Puzzles goes straight to a puzzle")
    func showPlace() async {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(model.showPlace(.watch) == nil, "no board is open, so nothing closes")
        #expect(model.railView == .watch)
        #expect(await model.openGame(id: "dm1lowtm"))
        let close = model.showPlace(.games)
        await close?.value
        #expect(close != nil)
        #expect(model.surface == .overview && model.railView == .games)
        let puzzle = model.showPlace(.puzzles)
        await puzzle?.value
        #expect(model.railView == .puzzles)
        if case .puzzle = model.surface {} else { Issue.record("Puzzles opened no puzzle: \(model.surface)") }
    }

    @Test("The commands run showPlace")
    func commandsRun() async {
        let model = Harness.make().model
        await model.start()
        await model.run(.showPuzzles)
        #expect(model.railView == .puzzles)
        await model.run(.showWatch)
        #expect(model.railView == .watch)
        #expect(await model.openGame(id: "dm1lowtm"))
        model.railView = .games
        await model.run(.showGames)
        #expect(model.surface == .overview)
    }

    @Test("The switch's segments call it")
    func segments() async {
        let model = Harness.make().model
        await model.start()
        let panel = RailPanel(model: model)
        panel.place(in: CGRect(x: 0, y: 0, width: 218, height: 924))
        panel.layout()
        #expect(await model.openGame(id: "dm1lowtm"))
        model.railView = .games
        panel.activate(.segment(.games))
        await panel.pending?.value
        #expect(model.surface == .overview)
    }

    // Tiles

    @Test("A tile answers enter and exit only, with the pointing hand, and lets every click through")
    func tileTracking() async {
        let model = Harness.make().model
        await model.start()
        let panel = overviewPanel(model)
        let view = panel.tileView("dm1lowtm")
        #expect(view != nil)
        let options = TileHoverView.trackingOptions
        #expect(options.contains(.mouseEnteredAndExited) && options.contains(.inVisibleRect))
        #expect(!options.contains(.mouseMoved) && !options.contains(.cursorUpdate))
        view?.updateTrackingAreas()
        #expect(view?.trackingAreas.count == 1 && view?.trackingAreas.first?.options == options)
        #expect(TileHoverView.cursor == NSCursor.pointingHand)
        #expect(view?.hitTest(CGPoint(x: 5, y: 5)) == nil)
        #expect(panel.trackingAreas.isEmpty)
    }

    @Test("A band in the rowHover tone sits behind the hovered tile and cuts in and out")
    func tileBand() async throws {
        let model = Harness.make().model
        await model.start()
        let panel = overviewPanel(model)
        #expect(panel.hoverBand.isHidden)
        panel.tileEntered("dm1lowtm")
        #expect(panel.hoveredTile == "dm1lowtm" && !panel.hoverBand.isHidden)
        let index = try #require(panel.content.items.firstIndex { $0.id == "dm1lowtm" })
        let tile = panel.grid.frame(of: index)
        #expect(panel.hoverBand.frame.contains(tile))
        #expect(panel.hoverBand.backgroundColor == panel.palette[.rowHover])
        #expect(panel.hoverBand.animationKeys() == nil)
        panel.tileEntered("dm2danve")
        panel.tileExited("dm1lowtm")
        #expect(panel.hoveredTile == "dm2danve")
        panel.tileExited("dm2danve")
        #expect(panel.hoveredTile == nil && panel.hoverBand.isHidden)
        #expect(panel.target == panel.content.items.first { $0.kind == .game }?.id, "the target frame stays the keyboard's")
        let layers = panel.layer?.sublayers ?? []
        #expect(layers.allSatisfy { $0.animationKeys() == nil })
    }

    // Puzzles

    @Test("Puzzles' overview offers Next puzzle, with or without a game in progress")
    func puzzleMessage() async {
        let quiet = Harness.make(populated: false)
        quiet.model.puzzles.source = { PuzzleSet(text: puzzleRows) }
        await quiet.model.start()
        quiet.model.railView = .puzzles
        guard case .message(let open) = RailBuilder.overview(quiet.model, now: quiet.now) else {
            Issue.record("expected a message")
            return
        }
        #expect(open.title == "Puzzles")
        #expect(open.actions.map(\.title) == ["Next puzzle"] && open.actions.first?.action == .nextPuzzle)
        #expect(open.note == "Open Next puzzle in the sidebar.")

        let panel = overviewPanel(quiet.model)
        panel.perform(.nextPuzzle)
        await panel.pending?.value
        #expect(quiet.model.surface != .overview)

        let busy = Harness.make(populated: true)
        busy.model.puzzles.source = { PuzzleSet(text: puzzleRows) }
        await busy.model.start()
        busy.model.railView = .puzzles
        guard case .message(let beside) = RailBuilder.overview(busy.model, now: busy.now) else {
            Issue.record("expected a message")
            return
        }
        #expect(beside.actions.map(\.title) == ["Next puzzle"] && beside.actions.first?.action == .nextPuzzle)
    }

    @Test("With the sidebar hidden the message drops the words that point at it")
    func puzzleMessageWithoutSidebar() async {
        let quiet = Harness.make(populated: false)
        quiet.model.puzzles.source = { PuzzleSet(text: puzzleRows) }
        await quiet.model.start()
        quiet.model.railView = .puzzles
        quiet.model.toggleRail()
        guard case .message(let message) = RailBuilder.overview(quiet.model, now: quiet.now) else {
            Issue.record("expected a message")
            return
        }
        #expect(message.note == nil)
        #expect(message.actions.map(\.title) == ["Next puzzle"])
    }

    @Test("The Next puzzle command is available whenever the row would open a puzzle")
    func nextPuzzleAvailability() async {
        let harness = Harness.make(populated: false)
        harness.model.puzzles.source = { PuzzleSet(text: puzzleRows) }
        await harness.model.start()
        let model = harness.model
        model.railView = .puzzles
        let row = RailBuilder.puzzleSection(model).items[0]
        #expect(row.title == "Next puzzle")
        #expect(model.command(.nextPuzzle)?.isAvailable == true)
        #expect(RailOpen.nextPuzzle(model: model, openURL: { _ in }) != nil)
        await model.run(.nextPuzzle)
        #expect(model.surface != .overview)
        await model.showPuzzleAnswer()
        #expect(RailBuilder.puzzleSection(model).items[0].title == "Next puzzle")
        #expect(model.command(.nextPuzzle)?.isAvailable == true)
        #expect(RailOpen.nextPuzzle(model: model, openURL: { _ in }) != nil)
    }

    // The sidebar's first hide

    private func defaults() throws -> (UserDefaults, () -> Void) {
        let name = "bedford.grid.tests." + UUID().uuidString
        let suite = try #require(UserDefaults(suiteName: name))
        return (suite, { suite.removePersistentDomain(forName: name) })
    }

    @Test("The first time the sidebar is hidden with a game open the status line says how to bring it back, once")
    func calmHint() async throws {
        let (suite, clean) = try defaults()
        defer { clean() }
        let harness = Harness.make(defaults: suite)
        let model = harness.model
        await model.start()
        #expect(await model.openGame(id: "dm1lowtm"))
        _ = await eventually { model.play != nil }
        model.toggleRail()
        #expect(model.play?.statusLine == "Sidebar hidden. Cmd-S shows it.")
        #expect(suite.bool(forKey: AppModel.sidebarHintKey))
        model.toggleRail()
        model.say("Something else.")
        model.toggleRail()
        #expect(model.play?.statusLine == "Something else.")
    }

    @Test("The hint waits for a board, and a model with no stored defaults never says it or writes")
    func calmHintQuiet() async throws {
        let (suite, clean) = try defaults()
        defer { clean() }
        let harness = Harness.make(defaults: suite)
        await harness.model.start()
        harness.model.toggleRail()
        #expect(!suite.bool(forKey: AppModel.sidebarHintKey))

        let demo = Harness.make()
        await demo.model.start()
        #expect(await demo.model.openGame(id: "dm1lowtm"))
        _ = await eventually { demo.model.play != nil }
        demo.model.toggleRail()
        #expect(demo.model.play?.statusLine != "Sidebar hidden. Cmd-S shows it.")
    }

    @Test("In Review the hint is the announcement")
    func calmHintInReview() async throws {
        let (suite, clean) = try defaults()
        defer { clean() }
        let harness = Harness.make(populated: false, defaults: suite)
        await harness.model.start()
        #expect(await harness.model.openReview(of: "df01legl") == .opened)
        harness.model.toggleRail()
        #expect(await eventually { harness.model.replay?.statusLine == "Sidebar hidden. Cmd-S shows it." })
    }
}
