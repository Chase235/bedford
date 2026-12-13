import AppKit
import Board
import Design
import Foundation
import Game
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("The stage")
struct StageViewTests {
    @Test("Calm is the sidebar hidden: ratings and taken pieces go, nothing moves, and it comes back as it was")
    func calm() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        #expect(!stage.railContainer.isHidden)
        #expect(stage.topStrip.showsRating && stage.topStrip.takenCount > 0)
        let board = stage.boardView.frame, rail = stage.railContainer.frame
        await rig.stage.run(.toggleRail)
        stage.sync()
        #expect(rig.model.mode == .calm)
        #expect(stage.railContainer.isHidden)
        #expect(!stage.topStrip.showsRating && stage.topStrip.takenCount == 0)
        #expect(!stage.bottomStrip.showsRating && stage.bottomStrip.takenCount == 0)
        #expect(stage.boardView.frame == board && stage.railContainer.frame == rail)
        #expect(!stage.boardView.isHidden && !stage.statusLine.isHidden)
        await rig.stage.run(.toggleRail)
        stage.sync()
        #expect(!stage.railContainer.isHidden)
        #expect(stage.topStrip.showsRating)
    }

    @Test("Full screen is not calm: the sidebar and Moves stay, the strips keep their details")
    func fullScreen() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        rig.model.setFullScreen(true)
        stage.sync()
        #expect(rig.model.mode == .windowed && rig.model.isFullScreen)
        #expect(!stage.railContainer.isHidden && !stage.rail.record.isHidden)
        #expect(stage.topStrip.showsRating && stage.topStrip.takenCount > 0)
        rig.model.setFullScreen(false)
        stage.sync()
        #expect(!stage.railContainer.isHidden && !stage.rail.record.isHidden)
    }

    @Test("Cmd-L hides the game container and Cmd-S the sidebar, one at a time")
    func panels() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        #expect(!rig.stage.column.isHidden)
        await rig.stage.run(.toggleRecord)
        rig.stage.sync()
        #expect(rig.stage.column.isHidden && !rig.stage.railContainer.isHidden)
        await rig.stage.run(.toggleRail)
        rig.stage.sync()
        #expect(rig.stage.railContainer.isHidden)
    }

    @Test("With no game open the board's area is empty and the overview fills the page under the header")
    func overview() async throws {
        let rig = await StageRig()
        let stage = rig.stage
        #expect(stage.boardView.isHidden && stage.statusLine.isHidden && stage.topStrip.isHidden)
        #expect(!stage.overviewContainer.isHidden && stage.overviewContainer.frame == stage.geometry.pageBody)
        #expect(!stage.railContainer.isHidden && stage.column.isHidden && !stage.rail.hasMovesLine)
    }

    @Test("The coordinates and the strips turn with the board")
    func turned() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        #expect(stage.coordinates.files.joined() == "abcdefgh" && stage.coordinates.ranks.joined() == "87654321")
        #expect(stage.boardView.filesLeftToRight.map { Array("abcdefgh")[$0] }.map(String.init) == stage.coordinates.files)
        let me = stage.bottomStrip.state?.name
        rig.model.flipBoard()
        stage.sync()
        #expect(stage.coordinates.files.joined() == "hgfedcba" && stage.coordinates.ranks.joined() == "12345678")
        #expect(stage.boardView.filesLeftToRight.map { Array("abcdefgh")[$0] }.map(String.init) == stage.coordinates.files)
        #expect(stage.topStrip.state?.name == me)
        #expect(stage.boardView.model.orientation == .black)
    }

    @Test("A game opened with an unseen move plays that one move, once")
    func unseen() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        #expect(rig.stage.boardView.unseenCount == 1)
        rig.stage.sync()
        #expect(!rig.stage.lastSyncPlayedMove && rig.stage.boardView.unseenCount == 1)
        #expect(rig.model.seen["dm1lowtm"] == rig.model.play?.plyCount)
        await rig.model.openOverview()
        rig.stage.sync()
        _ = await rig.model.openGame(id: "dm1lowtm")
        _ = await eventually { rig.model.play != nil }
        rig.stage.sync()
        #expect(!rig.stage.lastSyncPlayedMove && rig.stage.boardView.unseenCount == 1)
    }

    @Test("A ply is recorded as seen only while the game as it stands is shown")
    func seenOnlyAtNow() async throws {
        let rig = await StageRig(open: "dm0rapid")
        let stage = rig.stage
        #expect(stage.handle(key: 123, flags: [], characters: nil, isRepeat: false, down: true))
        #expect(await eventually { rig.model.play?.isViewingEarlier == true })
        rig.model.seen.keep(only: [])
        stage.sync()
        #expect(rig.model.seen["dm0rapid"] == nil)
        #expect(stage.handle(key: 125, flags: [], characters: nil, isRepeat: false, down: true))
        #expect(await eventually { rig.model.play?.isViewingEarlier == false })
        stage.sync()
        #expect(rig.model.seen["dm0rapid"] == rig.model.play?.plyCount)
    }

    @Test("Only the opponent's move arrives as a move")
    func arrivals() {
        let before = position("e4")
        var old = BoardModel(position: before, movableSide: .white)
        old.lastMove = before.move(san: "e4").map { _ in Move(uci: "e2e4")! }
        let after = position("e4 e5")
        var new = BoardModel(position: after, lastMove: Move(uci: "e7e5")!, movableSide: .white)
        #expect(BoardChange.between(old, new) == .arriving(Move(uci: "e7e5")!))
        new.viewingEarlier = true
        #expect(BoardChange.between(old, new) == .update)
        let mine = BoardModel(position: position("e4"), lastMove: Move(uci: "e2e4")!, movableSide: .white)
        #expect(BoardChange.between(BoardModel(position: .start, movableSide: .white), mine) == .update)
    }

    @Test("Typed keys reach the model and the status line shows them, Return plays the move")
    func typed() async throws {
        let rig = await StageRig(open: "dm0rapid")
        let stage = rig.stage
        for character in ["N", "f"] {
            #expect(stage.handle(key: 0, flags: [], characters: character, isRepeat: false, down: true))
        }
        stage.sync()
        #expect(stage.statusLine.content.text.hasPrefix("Nf"))
        #expect(stage.handle(key: 0, flags: [], characters: "3", isRepeat: false, down: true))
        stage.sync()
        #expect(stage.statusLine.content.text == "Nf3. Return plays it.")
        #expect(stage.handle(key: 51, flags: [], characters: nil, isRepeat: false, down: true))
        stage.sync()
        #expect(stage.statusLine.content.text.hasPrefix("Nf"))
        stage.handleEscape()
        stage.sync()
        #expect(stage.statusLine.content.text == "Your move")
        for character in ["N", "f", "3"] { _ = stage.handle(key: 0, flags: [], characters: character, isRepeat: false, down: true) }
        #expect(stage.handle(key: 36, flags: [], characters: "\r", isRepeat: false, down: true))
        #expect(await eventually { rig.model.play?.plyCount == 13 })
    }

    @Test("Plain arrows step through the game, and a command key is not taken")
    func arrows() async throws {
        let rig = await StageRig(open: "dm0rapid")
        let stage = rig.stage
        #expect(stage.handle(key: 123, flags: [], characters: nil, isRepeat: false, down: true))
        #expect(await eventually { rig.model.play?.isViewingEarlier == true })
        stage.sync()
        #expect(stage.statusLine.content.text.hasSuffix("Down or Back to now returns."))
        #expect(!stage.handle(key: 123, flags: [.command], characters: nil, isRepeat: false, down: true))
        #expect(!stage.handle(key: 123, flags: [.option], characters: nil, isRepeat: false, down: true))
    }

    @Test("The board has the keyboard when a game opens, and an overlay hands it back")
    func focus() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        #expect(rig.window.firstResponder === rig.stage.boardView)
        rig.stage.overlayWillOpen()
        rig.window.makeFirstResponder(nil)
        #expect(rig.stage.overlayIsOpen)
        rig.stage.overlayDidClose()
        #expect(rig.window.firstResponder === rig.stage.boardView)
    }

    @Test("Bare-key commands wait for the board to have the keyboard")
    func bareKeys() async throws {
        let rig = await StageRig(open: "dm0rapid")
        #expect(rig.stage.canRun(.stepBack))
        rig.window.makeFirstResponder(nil)
        #expect(!rig.stage.canRun(.stepBack))
        #expect(rig.stage.canRun(.newGame))
    }

    @Test("The menu carries every key from spec/04, read from the command table")
    func menu() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let menu = StageMenu(stage: rig.stage)
        func item(_ id: CommandID) -> NSMenuItem { menu.item(for: id)! }
        #expect(item(.settings).keyEquivalent == "," && item(.settings).keyEquivalentModifierMask == [.command])
        #expect(item(.palette).keyEquivalent == "p" && item(.palette).keyEquivalentModifierMask == [.command, .shift])
        #expect(item(.toggleRail).keyEquivalent == "s" && item(.toggleRecord).keyEquivalent == "l")
        #expect(item(.readList).keyEquivalent == "r" && item(.newGame).keyEquivalent == "n")
        #expect(item(.openOverview).keyEquivalent == "0" && item(.nextGame).keyEquivalent == "j")
        #expect(item(.previousGame).keyEquivalentModifierMask == [.command, .shift])
        #expect(item(.openRow9).keyEquivalent == "9" && item(.openRow1).keyEquivalent == "1")
        #expect(item(.toggleSound).keyEquivalentModifierMask == [.option] && item(.flipBoard).keyEquivalentModifierMask == [.option])
        #expect(item(.stepBack).keyEquivalentModifierMask.isEmpty)
        let titles = menu.menu.items.map(\.title)
        #expect(titles == ["Bedford", "File", "Edit", "View", "Game", "Window", "Help"])
        #expect(menu.menu.items.last?.submenu?.items.isEmpty == true)
        for id in CommandID.allCases where id != .signIn && id != .signOut {
            #expect(menu.item(for: id) != nil || id == .abort, "missing \(id)")
        }
        #expect(menu.validateMenuItem(item(.newGame)))
        #expect(!menu.validateMenuItem(item(.takeBackMove)))
        menu.refreshTitles()
        #expect(item(.toggleSound).title == "Sound off")
    }

    @Test("The window is built as pli builds its own")
    func window() async throws {
        let harness = Harness.make()
        let made = StageWindow(model: harness.model)
        let window = made.window
        #expect(window.titleVisibility == .hidden && window.titlebarAppearsTransparent)
        #expect(window.styleMask.contains(.fullSizeContentView) && window.collectionBehavior.contains(.fullScreenPrimary))
        #expect(window.contentMinSize == StageLayout.minimumContentSize)
        #expect(window.contentView === made.stage)
    }
}
