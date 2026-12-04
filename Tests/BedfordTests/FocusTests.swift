import AppKit
import Game
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("Focus")
struct FocusTests {
    private func placed(_ rig: StageRig) async throws {
        let move = try #require(rig.model.play?.board.position.move(san: "Qd2"))
        await rig.model.place(move)
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        rig.stage.sync()
    }

    private func focused(_ id: String = "dm1lowtm", size: CGSize = CGSize(width: 1512, height: 944)) async -> StageRig {
        let rig = await StageRig(size: size, open: id)
        await rig.stage.run(.focus)
        rig.stage.sync()
        return rig
    }

    @Test("Focus needs a board, and going to all games ends it")
    func needsBoard() async {
        let rig = await StageRig()
        #expect(rig.model.command(.focus)?.isAvailable == false)
        _ = await rig.model.openGame(id: "dm1lowtm")
        #expect(await eventually { rig.model.play != nil })
        #expect(rig.model.command(.focus)?.isAvailable == true)
        await rig.model.run(.focus)
        #expect(rig.model.focusIsOn)
        await rig.model.run(.openOverview)
        #expect(!rig.model.focusIsOn)
    }

    @Test("Only the board shows, larger and centered, and leaving puts everything back")
    func onlyTheBoard() async {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage, before = stage.boardView.frame
        await stage.run(.focus)
        stage.sync()
        let board = stage.boardView.frame
        #expect(board.width > before.width)
        #expect(abs(board.midX - stage.bounds.midX) <= 1 && abs(board.midY - stage.bounds.midY) <= 1)
        #expect(!stage.boardView.isHidden && !stage.coordinates.isHidden)
        for part in [stage.railContainer, stage.header, stage.column, stage.topStrip, stage.bottomStrip, stage.statusLine] as [NSView] {
            #expect(part.isHidden, "\(type(of: part)) shows")
        }
        await stage.run(.focus)
        stage.sync()
        #expect(stage.boardView.frame == before)
        #expect(!stage.railContainer.isHidden && !stage.header.isHidden && !stage.column.isHidden && !stage.bottomStrip.isHidden)
        #expect(stage.leaveFocus.isHidden)
    }

    @Test("The Leave focus button shows on screen and a click leaves")
    func button() async {
        let rig = await focused()
        let button = rig.stage.leaveFocus
        #expect(!button.isHidden && rig.stage.bounds.contains(button.frame))
        let middle = CGPoint(x: button.frame.midX, y: button.frame.midY)
        #expect(rig.stage.hitTest(rig.stage.convert(middle, to: rig.stage.superview)) === button)
        button.onPress?()
        rig.stage.sync()
        #expect(!rig.model.focusIsOn && button.isHidden)
    }

    @Test("A placed move brings Send and Take back, and sending it puts them away")
    func sending() async throws {
        let rig = await focused()
        try await placed(rig)
        #expect(!rig.stage.statusLine.isHidden)
        #expect(rig.stage.statusLine.buttons.map(\.title) == ["Send", "Take back move"])
        #expect(abs(rig.stage.statusLine.frame.midX - rig.stage.bounds.midX) <= 1)
        #expect(rig.stage.statusLine.frame.minY >= rig.stage.geometry.module.maxY)
        await rig.model.sendPlaced()
        #expect(await eventually { rig.model.play?.board.placedMove == nil })
        rig.stage.sync()
        #expect(rig.stage.statusLine.isHidden)
    }

    @Test("Escape takes back a placed move first, and leaves on the next press")
    func escape() async throws {
        let rig = await focused()
        try await placed(rig)
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.play?.board.placedMove == nil })
        #expect(rig.model.focusIsOn)
        rig.stage.handleEscape()
        #expect(!rig.model.focusIsOn && rig.model.surface != .overview)
    }

    @Test("A real-time game keeps both clocks and nothing else of the strips")
    func clocks() async {
        let rig = await focused("dm0rapid")
        for strip in [rig.stage.topStrip, rig.stage.bottomStrip] {
            #expect(!strip.isHidden && !strip.clockText.isEmpty)
            #expect(!strip.showsName && !strip.showsRating && strip.takenCount == 0)
        }
    }

    @Test("A line that only says whose move it is stays hidden, and one with news shows")
    func news() async {
        let rig = await focused()
        #expect(rig.model.play?.statusRests == true)
        rig.model.say("Lichess refused that move.")
        rig.stage.sync()
        #expect(!rig.stage.statusLine.isHidden)
    }

    @Test("The next game takes the board's place and focus stays on")
    func nextGame() async {
        let rig = await focused()
        let first = rig.model.surface
        await rig.stage.run(.nextGame)
        #expect(await eventually { rig.model.play != nil && rig.model.surface != first })
        rig.stage.sync()
        #expect(rig.model.focusIsOn && rig.model.surface != .overview && !rig.stage.boardView.isHidden)
        #expect(rig.stage.overviewContainer.isHidden)
    }

    @Test("An opening that brings no board ends focus")
    func noBoard() async {
        let rig = await focused()
        let swap = await rig.model.swapBoard()
        #expect(rig.model.focusIsOn)
        swap.end()
        #expect(!rig.model.focusIsOn && rig.model.boardSwaps == 0)
    }

    @Test("The board has the keyboard after a click on either focus button")
    func keyboard() async {
        let rig = await StageRig(open: "dm1lowtm")
        rig.window.makeFirstResponder(rig.stage.header.focus)
        rig.stage.header.focus.onPress?()
        rig.stage.sync()
        #expect(rig.window.firstResponder === rig.stage.boardView)
        rig.window.makeFirstResponder(rig.stage.leaveFocus)
        rig.stage.leaveFocus.onPress?()
        rig.stage.sync()
        #expect(rig.window.firstResponder === rig.stage.boardView)
    }

    @Test("Holding Escape leaves focus and goes no further")
    func heldEscape() async {
        let rig = await focused()
        _ = rig.stage.handle(key: 53, flags: [], characters: nil, isRepeat: false, down: true)
        rig.stage.sync()
        for _ in 0..<5 { _ = rig.stage.handle(key: 53, flags: [], characters: nil, isRepeat: true, down: true) }
        await settle()
        #expect(!rig.model.focusIsOn && rig.model.surface != .overview)
    }

    @Test("The smallest window still holds the board and the button, apart from each other")
    func smallest() async {
        let rig = await focused(size: StageLayout.minimumContentSize)
        #expect(rig.stage.bounds.contains(rig.stage.geometry.module))
        #expect(!rig.stage.leaveFocus.frame.intersects(rig.stage.boardView.frame))
    }

    @Test("The sidebar and Moves cannot change out of sight")
    func hiddenPanels() async {
        let rig = await focused()
        #expect(rig.model.command(.toggleRail)?.isAvailable == false && rig.model.command(.toggleRecord)?.isAvailable == false)
    }

    @Test("Puzzles keep their words and buttons")
    func puzzle() async {
        let rig = await StageRig(populated: false)
        #expect(await rig.model.openNextPuzzle() == .opened)
        rig.stage.sync()
        await rig.stage.run(.focus)
        rig.stage.sync()
        #expect(rig.model.focusIsOn && !rig.stage.statusLine.isHidden && !rig.stage.statusLine.content.text.isEmpty)
    }
}

@MainActor
@Suite("Focus and full screen")
struct FocusWindowTests {
    /// The full-screen state and how often it was asked to change.
    final class Screen {
        var isFull = false
        var asks = 0
    }

    private func made() async -> (StageWindow, AppModel, Screen) {
        let harness = Harness.make()
        await harness.model.start()
        _ = await harness.model.openGame(id: "dm1lowtm")
        _ = await eventually { harness.model.play != nil }
        let window = StageWindow(model: harness.model), screen = Screen()
        window.isFull = { screen.isFull }
        window.toggleFull = { screen.asks += 1 }
        return (window, harness.model, screen)
    }

    private let note = Notification(name: .init("test"))

    private func enter(_ w: StageWindow, _ s: Screen) {
        w.windowWillEnterFullScreen(note)
        s.isFull = true
        w.windowDidEnterFullScreen(note)
    }

    private func exit(_ w: StageWindow, _ s: Screen) {
        w.windowWillExitFullScreen(note)
        s.isFull = false
        w.windowDidExitFullScreen(note)
    }

    @Test("Focus takes a window full screen and gives it back")
    func thereAndBack() async {
        let (window, model, screen) = await made()
        model.toggleFocus()
        window.followFocus()
        #expect(screen.asks == 1)
        enter(window, screen)
        #expect(screen.asks == 1 && model.focusIsOn)
        model.leaveFocus()
        window.followFocus()
        #expect(screen.asks == 2)
        exit(window, screen)
        #expect(screen.asks == 2)
    }

    @Test("A window already full screen stays so")
    func alreadyFull() async {
        let (window, model, screen) = await made()
        enter(window, screen)
        model.toggleFocus()
        window.followFocus()
        model.leaveFocus()
        window.followFocus()
        #expect(screen.asks == 0)
    }

    @Test("Leaving during the slide still brings the window back out")
    func leftEarly() async {
        let (window, model, screen) = await made()
        model.toggleFocus()
        window.followFocus()
        window.windowWillEnterFullScreen(note)
        model.leaveFocus()
        window.followFocus()
        #expect(screen.asks == 1)
        screen.isFull = true
        window.windowDidEnterFullScreen(note)
        #expect(await eventually { screen.asks == 2 })
        exit(window, screen)
        await settle()
        #expect(screen.asks == 2)
        enter(window, screen)
        await settle()
        #expect(screen.asks == 2, "a later full screen of the player's own was undone")
    }

    @Test("Leaving full screen by hand ends focus")
    func byHand() async {
        let (window, model, screen) = await made()
        model.toggleFocus()
        window.followFocus()
        enter(window, screen)
        exit(window, screen)
        window.followFocus()
        #expect(!model.focusIsOn && screen.asks == 1)
    }
}
