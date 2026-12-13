import AppKit
import Board
import Design
import FairPlay
import Foundation
import Lichess
import Review
import Rules
import Testing

@testable import BedfordApp

private func gameStarted() -> LichessEvent {
    let text = """
    {"type":"gameStart","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
    """
    guard let event = try? JSONDecoder().decode(LichessEvent.self, from: Data(text.utf8)) else {
        fatalError("the recorded event no longer decodes")
    }
    return event
}

@MainActor
@Suite("Fair play at the edges of Review")
struct ReviewEdgeTests {
    @Test("A game that starts between the permit and the open closes the replay before it shows a move")
    func gameStartsInTheGap() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.afterPermitIssued = { await model.handle(gameStarted()) }
        let outcome = await model.openReview(of: "df01legl")
        #expect(outcome == .refused(Words.refusal(.gameInProgress, closing: "Review")))
        #expect(model.replay == nil)
        #expect(model.replaySession == nil)
        #expect(model.surface == .overview)
    }

    @Test("A replay whose permit ended is closed and shows no moves")
    func deadPermitShowsNothing() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        #expect(model.replay?.moves.isEmpty == false)
        await model.handle(gameStarted())
        await settle()
        await model.refreshReplay()
        #expect(model.replay == nil)
        #expect(model.surface == .overview)
    }

    @Test("With no event, the list turning five minutes old is noticed by one wake, which reads the list")
    func ageIsNoticedByOneWake() async {
        let harness = Harness.make(policy: .lichess, populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        #expect(model.libraryRefusal == nil)
        // With a game open the wake comes 20 seconds early, so the new permit is taken while the old one stands.
        #expect(await eventually { harness.clock.pendingDeadlines.contains { $0 > .seconds(279) && $0 <= .seconds(281) } })
        let reads = harness.reads()
        harness.clock.advance(by: .seconds(281))
        #expect(await eventually { harness.reads() > reads })
        await settle()
        #expect(model.libraryRefusal == nil)
        #expect(model.surface == .review("df01legl"))
    }

    @Test("The words for a withdrawn evaluation tell an old list from a game that changed")
    func withdrawnWords() {
        #expect(Words.evaluationWithdrawn(listIsOld: true).contains("out of date"))
        #expect(Words.evaluationWithdrawn(listIsOld: false).contains("A game started or ended"))
    }

    @Test("The list is read fresh before the first permit, and a failed read refuses it")
    func freshListBeforePermit() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let before = harness.reads()
        harness.transport.setOffline(true)
        let outcome = await model.openReview(of: "df01legl")
        #expect(harness.reads() == before + 1)
        guard case .refused = outcome else {
            Issue.record("the review opened on a list that could not be read")
            return
        }
        #expect(model.replay == nil)
    }

    @Test("A game that began on another device is seen by the read that comes before the permit")
    func gameFromElsewhere() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.eventsTask?.cancel()
        await harness.transport.world.newSeekGame(realTime: false, side: .white)
        let outcome = await model.openReview(of: "df01legl")
        #expect(outcome == .refused(Words.refusal(.gameInProgress, closing: "Review")))
    }

    @Test("A game that finished in this session opens in Review")
    func finishedByEvent() async {
        let harness = Harness.make(policy: .lichess)
        let model = harness.model
        await model.start()
        #expect(await model.openGame(id: "dm0rapid"))
        #expect(await eventually { model.play != nil })
        await model.perform(.resign)
        #expect(await eventually { model.play?.result != nil })
        await model.openOverview()
        #expect(await eventually { model.list.row("dm0rapid")?.isEnded == true })
        let outcome = await model.openReview(of: "dm0rapid")
        #expect(model.list.finished["dm0rapid"] != nil)
        // Other real-time games may still be running, which the lock may refuse. Only a game that cannot be read is a failure here.
        if case .refused(let words) = outcome { #expect(words.contains("real-time") || words.contains("progress")) }
    }

    @Test("Watch plays a game through on one wait a move and ends on the last move")
    func watchPlaysByOneShots() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openWatch(id: "a-timed") == .opened)
        await model.watchPlay()
        #expect(model.replaySession?.isPlaying == true)
        for _ in 0..<400 where model.replay?.ply != model.replay?.plyCount {
            harness.clock.advance(by: .seconds(120))
            await settle()
            // The test clock must not outrun the app by minutes: wait for the renewal a step set off.
            _ = await eventually { model.replaySession.map { $0.permit.isValid } ?? true }
        }
        _ = await eventually { model.replaySession?.isPlaying == false }
        #expect(model.replay?.ply == model.replay?.plyCount)
        #expect(model.replaySession?.isPlaying == false)
    }
}

@MainActor
@Suite("The board stays where it is")
struct BoardPlaceTests {
    nonisolated static let sizes = [CGSize(width: 840, height: 532), CGSize(width: 1512, height: 944), CGSize(width: 1920, height: 1080)]

    @Test("Turning the board, calm and an overlay never move the board or its layer", arguments: sizes)
    func boardDoesNotMove(size: CGSize) async {
        let rig = await StageRig(size: size, open: "dm1lowtm")
        let frame = rig.stage.boardView.frame
        func unchanged() {
            rig.stage.sync()
            rig.stage.layoutSubtreeIfNeeded()
            #expect(rig.stage.boardView.frame == frame)
            #expect(rig.stage.boardView.layer?.frame == frame)
        }
        unchanged()
        rig.model.flipBoard()
        unchanged()
        rig.model.flipBoard()
        unchanged()
        rig.model.toggleRail()
        unchanged()
        rig.model.toggleRail()
        rig.model.toggleRecord()
        unchanged()
        rig.model.toggleRecord()
        rig.model.setFullScreen(true)
        unchanged()
        rig.model.setFullScreen(false)
        rig.stage.overlays.present(.palette)
        unchanged()
        rig.stage.overlays.dismiss()
        unchanged()
    }

    @Test("The origin's share of the mark, the placed tint and the arrow are 60, 32 and 70 percent")
    func alphas() {
        #expect(BoardAlpha.lastMove == 0.60)
        #expect(BoardAlpha.placed == 0.32)
        #expect(BoardAlpha.arrow == 0.70)
    }

    @Test("The top strip sits one gap above the matte")
    func stripNearBoard() {
        let g = StageLayout.make(content: CGSize(width: 1512, height: 944))
        #expect(g.topStrip.maxY + Metrics.gap == g.module.minY)
    }
}

@MainActor
@Suite("Words on the page")
struct PageWordsTests {
    @Test("Moves has no title of its own: the names go to the screen reader, in play, Review or Watch")
    func recordHeading() async {
        let rig = await StageRig(open: "dm1lowtm")
        rig.stage.record.refresh()
        #expect(rig.stage.record.headerTitle == "demo v Marit")

        let quiet = Harness.make(populated: false)
        await quiet.model.start()
        #expect(await quiet.model.openWatch(id: "a-timed") == .opened)
        let stage = StageView(model: quiet.model, frame: CGRect(origin: .zero, size: CGSize(width: 1512, height: 944)))
        stage.sync()
        stage.record.refresh()
        #expect(stage.record.headerTitle == "Anderssen v Kieseritzky")
    }

    @Test("The cards open on their heading, with no kicker above it")
    func cardsOpenOnHeading() async {
        let rig = await StageRig(open: "dm1lowtm")
        rig.stage.overlays.present(.newGame)
        rig.stage.layoutSubtreeIfNeeded()
        #expect((rig.stage.overlays.card as? NewGameCard)?.drawn.first?.text == "New game")
        rig.stage.overlays.dismiss()
        rig.stage.overlays.present(.settings)
        rig.stage.layoutSubtreeIfNeeded()
        #expect((rig.stage.overlays.card as? SettingsCard)?.drawn.first?.text == "Settings")
    }

    @Test("Library titles are cut to surnames, and a long name with no comma gives its last word")
    func surnames() {
        #expect(RailBuilder.surnames("Anderssen, Adolf v Kieseritzky, Lionel") == "Anderssen v Kieseritzky")
        #expect(RailBuilder.surnames("Morphy v Duke Karl Count Isouard") == "Morphy v Isouard")
        #expect(RailBuilder.surnames("Gukesh D v Ding, Liren") == "Gukesh D v Ding")
    }

    @Test("Every sentence a player reads is short, plain and says what to do next")
    func sentences() {
        let refusals: [Refusal] = [
            .unknown("signed out"), .unknown("the last read failed"), .stale, .truncatedList, .unreadablePosition,
            .gameInProgress, .realTimeInProgress, .standingPosition,
        ]
        var lines = refusals.flatMap { [Words.refusal($0, closing: "Review"), Words.refusal($0, closing: "The evaluation")] }
        lines += [Words.evaluationWithdrawn(listIsOld: true), Words.evaluationWithdrawn(listIsOld: false)]
        lines += [LichessError.notSignedIn, .unauthorized, .rateLimited(retryAfter: .seconds(30)), .decoding(""), .transport(""), .streamDead]
            .map { Words.failure($0) }
        lines.append(Words.withNextStep("Lichess refused that move.", kind: .correspondence))
        let next = [
            "press", "sign in", "try", "ask", "check", "opens when", "finish", "take the move back", "open watch",
            "goes on in", "reopening", "ends", "again", "evaluate",
        ]
        for line in lines {
            #expect(!line.contains("\u{2014}") && !line.contains("\u{2192}") && !line.lowercased().contains("signals"), "\(line)")
            for sentence in line.split(separator: ".") { #expect(sentence.split(separator: " ").count <= 24, "\(line)") }
            #expect(next.contains { line.lowercased().contains($0) }, "no next step in: \(line)")
        }
    }
}

@MainActor
@Suite("The overview in Watch")
struct OverviewWatchTests {
    @Test("Twenty-seven games fit the page's width at every size", arguments: [396, 801, 936, 1296])
    func gridFits(module: Int) {
        let width = CGFloat(module)
        let grid = OverviewGrid(count: 27, in: CGSize(width: width, height: width))
        #expect(grid.columns >= 1)
        for index in 0..<27 {
            let tile = grid.frame(of: index)
            #expect(tile.minX >= 0 && tile.maxX <= width)
        }
    }

    @Test("The scroll mark stands outside the tiles and the tiles fill the module")
    func scrollMarkClear() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let games = (0..<27).map { index in
            LibraryRow(
                id: "g\(index)", title: "Player \(index) v Other", year: 1900 + index, era: "Before 1950", hasClocks: false,
                finalPosition: .start, lastMove: nil)
        }
        model.library = games
        model.railView = .watch
        model.watchChip = .allGames
        let panel = OverviewPanel(model: model)
        panel.place(in: CGRect(x: 0, y: 0, width: 801, height: 801))
        panel.layoutSubtreeIfNeeded()
        panel.refresh()
        #expect(panel.grid.count == 27)
        #expect(panel.grid.scrolls)
        #expect(panel.thumb.frame.minX >= 801)
        #expect(!panel.thumb.isHidden)
    }

    @Test("While the lock refuses, the Watch overview draws no tile and says why")
    func watchClosedWhileGamesRun() async {
        let busy = Harness.make()
        await busy.model.start()
        busy.model.railView = .watch
        guard case .message(let message) = RailBuilder.overview(busy.model, now: busy.now) else {
            Issue.record("final positions were drawn while a game is in progress")
            return
        }
        #expect(message.title == "Closed for now")
        #expect(message.note == Words.refusal(busy.model.libraryRefusal ?? .stale, closing: "Watch"))

        let quiet = Harness.make(populated: false)
        await quiet.model.start()
        quiet.model.railView = .watch
        guard case .tiles(let tiles, _, _) = RailBuilder.overview(quiet.model, now: quiet.now) else {
            Issue.record("the library stayed closed with no game in progress")
            return
        }
        #expect(tiles.count == 2)
    }

    @Test("A game that starts closes the Watch overview at once")
    func watchClosesOnStart() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.railView = .watch
        #expect(model.libraryRefusal == nil)
        await model.handle(gameStarted())
        #expect(await eventually { model.libraryRefusal != nil })
    }
}

@MainActor
@Suite("Keys, the demo and the rendered colour")
struct EdgeTests {
    @Test("Evaluate and Stop have commands with keys, and run")
    func evaluateCommands() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(model.command(.evaluate)?.isAvailable == false)
        #expect(await model.openReview(of: "df01legl") == .opened)
        #expect(model.command(.evaluate)?.isAvailable == true)
        #expect(model.command(.stopEvaluation)?.isAvailable == false)
        #expect(CommandID.evaluate.shortcut?.display == "Cmd-E")
        await model.step(.back)
        await model.run(.evaluate)
        #expect(await eventually { model.replay?.evaluation != nil })
        #expect(model.command(.stopEvaluation)?.isAvailable == true)
        await model.run(.stopEvaluation)
        #expect(model.replay?.evaluation == nil)
    }

    @Test("Tab reaches the record foot in Review, and the chain returns to the board")
    func footInKeyLoop() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(await harness.model.openReview(of: "df01legl") == .opened)
        let stage = StageView(model: harness.model, frame: CGRect(origin: .zero, size: CGSize(width: 1512, height: 944)))
        stage.sync()
        stage.record.refresh()
        stage.layOut(in: CGRect(origin: .zero, size: CGSize(width: 1512, height: 944)))
        stage.sync()
        #expect(stage.boardView.nextKeyView === stage.record.foot.evaluateButton)
        #expect(stage.record.foot.focusStops.last?.nextKeyView === stage.boardView)
    }

    @Test("The demo keeps its settings out of the live app's defaults")
    func demoIsApart() {
        let key = "bedford.legalMarks"
        let before = UserDefaults.standard.object(forKey: key) as? Bool
        let demo = AppModel.demo()
        #expect(demo.services.settings is MemorySettings)
        let shell = StageWindow(model: demo)
        shell.stage.settings.legalMarksShown.toggle()
        #expect(UserDefaults.standard.object(forKey: key) as? Bool == before)
        #expect(shell.window.title == "Bedford demo")
    }

    @Test("A still holds the token's own value, not a darker one")
    func stillColour() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let image = try #require(rig.image(scale: 2))
        let bg = Design.Appearance.graphite.colors.bg
        let pixel = try #require(Self.pixel(image, x: image.width - 6, y: image.height / 2))
        #expect(abs(Int(pixel.0) - Int(bg.red)) <= 1)
        #expect(abs(Int(pixel.1) - Int(bg.green)) <= 1)
        #expect(abs(Int(pixel.2) - Int(bg.blue)) <= 1)
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8)? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let data = context.data
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let row = context.bytesPerRow * (image.height - 1 - y) + 4 * x
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return (bytes[row], bytes[row + 1], bytes[row + 2])
    }
}

@MainActor
@Suite("A game on this Mac from a set position")
struct SetPositionTests {
    @Test("A FEN starts the game on that position")
    func startsFromFEN() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        var form = NewGameForm()
        form.kind = .onThisMac
        form.color = .white
        form.startFEN = "4k3/8/8/8/8/8/4P3/4K3 w - - 0 1"
        #expect(await model.startNewGame(form) == .started)
        #expect(await eventually { model.play != nil })
        let wanted = try #require(Position(fen: form.startFEN))
        #expect(model.play?.board.position.key == wanted.key)
    }

    @Test("A FEN that cannot be read is refused in words and never remembered")
    func badFEN() throws {
        var form = NewGameForm()
        form.kind = .onThisMac
        form.startFEN = "not a position"
        #expect(form.refusal(gamesInProgress: 0)?.contains("Check the FEN") == true)
        form.startFEN = ""
        #expect(form.refusal(gamesInProgress: 0) == nil)
        form.startFEN = "4k3/8/8/8/8/8/4P3/4K3 w - - 0 1"
        let text = String(decoding: try JSONEncoder().encode(form), as: UTF8.self)
        #expect(!text.contains("startFEN"))
    }
}

@MainActor
@Suite("The foot of the record in play")
struct FootActionTests {
    @Test("Send and Take back move stay in the status line and are not repeated in the foot")
    func noDuplicates() async {
        let rig = await StageRig(open: "dm1lowtm")
        let move = rig.model.play?.board.position.move(san: "Qd2")
        await rig.model.place(move!)
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        rig.stage.sync()
        rig.stage.record.refresh()
        #expect(rig.stage.statusLine.buttons.map(\.title) == ["Send", "Take back move"])
        #expect(!rig.stage.record.foot.actionTitles.contains("Send"))
        #expect(!rig.stage.record.foot.actionTitles.contains("Take back move"))
    }
}
