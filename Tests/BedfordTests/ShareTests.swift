import AppKit
import Foundation
import Rules
import Testing

@testable import BedfordApp

private let sampleURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/sample.pgn")

private func sampleText() throws -> String { try String(contentsOf: sampleURL, encoding: .utf8) }

private let italian = "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"

@MainActor
@Suite("Copy and paste a game")
struct ShareTests {
    private func available(_ model: AppModel, _ id: CommandID) -> Bool { model.command(id)?.isAvailable == true }

    @Test("On a game in progress Copy PGN and Copy FEN are unavailable, say why, and write nothing")
    func closedOnAGameInProgress() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let model = rig.model
        #expect(model.play?.result == nil)
        #expect(!available(model, .copyPGN) && !available(model, .copyFEN))
        #expect(model.copyRefusal == AppModel.copyInProgressWords)
        #expect(model.copyText(.pgn) == nil && model.copyText(.fen) == nil)
        await model.run(.copyPGN)
        await model.run(.copyFEN)
        #expect(model.services.clipboard.read() == nil)

        let menu = StageMenu(stage: rig.stage)
        menu.refreshTitles()
        let item = try #require(menu.item(for: .copyPGN))
        #expect(!menu.validateMenuItem(item))
        #expect(item.toolTip == AppModel.copyInProgressWords)
        #expect(menu.item(for: .copyFEN)?.toolTip == AppModel.copyInProgressWords)
        #expect(!model.paletteEntries().contains { $0.id == .copyPGN || $0.id == .copyFEN })
    }

    @Test("With no game open, and on a game that ended but is not in Review, Copy stays closed with words")
    func closedOutsideReview() async {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(model.copyRefusal == AppModel.copyNothingWords)
        #expect(!available(model, .copyPGN))
        _ = await model.openGame(id: "dm0rapid")
        _ = await eventually { model.play != nil }
        await model.perform(.resign)
        _ = await eventually { model.play?.result != nil }
        #expect(model.copyRefusal == AppModel.copyEndedWords)
        #expect(!available(model, .copyPGN) && !available(model, .copyFEN))
    }

    @Test("In Review, Copy PGN writes the game and Copy FEN the position on the board")
    func copiesInReview() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openPGN(text: try sampleText(), name: "sample.pgn") == .opened)
        #expect(available(model, .copyPGN) && available(model, .copyFEN))
        #expect(model.copyRefusal == nil)

        await model.run(.copyPGN)
        let pgn = try #require(model.services.clipboard.read())
        let back = try #require(try PGN.parse(pgn).first)
        let held = try #require(model.replaySession?.record)
        #expect(back.moves.map(\.san) == held.moves.map(\.san))
        #expect(back.tags["White"] == held.tags["White"])
        #expect(model.replay?.statusLine == "Copied the PGN.")

        await model.step(.back)
        await model.step(.back)
        await model.run(.copyFEN)
        #expect(model.services.clipboard.read() == held.positions[43].fen)
        #expect(model.replay?.statusLine == "Copied the FEN of this position.")
    }

    @Test("A copied PGN leaves out stored evaluations and comments")
    func copyDropsEvaluations() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let text = """
        [Event "A test"]
        [White "A"]
        [Black "B"]
        [Result "*"]

        1. e4 { [%eval 0.31] best by test } e5 { [%eval 0.2] [%clk 0:05:00] } 2. Nf3 *
        """
        #expect(await model.openPGN(text: text, name: "noted.pgn") == .opened)
        let copied = try #require(model.copyText(.pgn))
        #expect(!copied.contains("eval") && !copied.contains("best by test"))
        #expect(copied.contains("e4") && copied.contains("Nf3"))
    }

    @Test("Watch copies too")
    func copiesInWatch() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        await model.loadLibrary()
        let id = try #require(model.library.first?.id)
        #expect(await model.openWatch(id: id) == .opened)
        #expect(available(model, .copyPGN) && available(model, .copyFEN))
        await model.run(.copyFEN)
        #expect(model.services.clipboard.read() != nil)
    }

    @Test("A pasted PGN opens in Review, and Cmd-V on the window takes the same path")
    func pastesPGN() async throws {
        let rig = await StageRig(populated: false)
        let model = rig.model
        model.services.clipboard.write(try sampleText())
        #expect(rig.stage.responds(to: #selector(StageView.paste(_:))))
        #expect(await rig.stage.pasteGame().value == .opened)
        #expect(model.surface == .review("file:" + AppModel.pastedGameName))
        #expect(model.replay?.plyCount == 45)
        #expect(model.fileNotice == nil)
    }

    @Test("Cmd-V under an open card does nothing, so a paste never opens a game behind it")
    func pasteWaitsForTheCard() async throws {
        let rig = await StageRig(populated: false)
        rig.model.services.clipboard.write(try sampleText())
        rig.stage.overlays.present(.settings)
        rig.stage.paste(nil)
        await settle()
        #expect(rig.model.replay == nil)
        rig.stage.overlays.dismiss()
        rig.stage.paste(nil)
        #expect(await eventually { rig.model.replay != nil })
    }

    @Test("A pasted FEN opens in Review as a position with no moves")
    func pastesFEN() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openPasted(text: "  " + italian + "\n") == .opened)
        #expect(model.surface == .review(AppModel.pastedPositionID))
        #expect(model.replay?.plyCount == 0 && model.replay?.ply == 0)
        #expect(model.replay?.board.position.fen == italian)
        #expect(model.copyText(.fen) == italian)
        #expect(available(model, .evaluate))

        // A FEN copied as the board alone is filled out with white to move.
        #expect(await model.openPasted(text: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR") == .opened)
        #expect(model.replay?.board.position.sideToMove == .white)
    }

    @Test("With a game in progress a paste is refused in the words a dropped file gets")
    func pasteTakesTheLock() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        guard case .refused(let dropped) = await model.openPGN(text: try sampleText(), name: "sample.pgn") else {
            Issue.record("the dropped file opened")
            return
        }
        #expect(await model.openPasted(text: try sampleText()) == .refused(dropped))
        #expect(model.fileNotice == dropped)
        #expect(await model.openPasted(text: italian) == .refused(dropped))
        #expect(model.fileNotice == dropped)
        #expect(model.surface == .overview && model.replay == nil)
    }

    @Test("An empty pasteboard, plain words and a broken FEN each say what to do")
    func pasteFailures() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openPasted() == .refused(AppModel.pasteEmptyWords))
        #expect(model.fileNotice == AppModel.pasteEmptyWords)
        #expect(await model.openPasted(text: "see you at eight") == .refused(AppModel.pasteEmptyWords))
        #expect(await model.openPasted(text: "8/8/8/8/8/8/8/8 w - - 0 1") == .refused(AppModel.pasteFENWords))
        #expect(await model.openPasted(text: "x/x/x/x/x/x/x/x") == .refused(AppModel.pasteFENWords))
        #expect(model.replay == nil)
        for words in [AppModel.pasteEmptyWords, AppModel.pasteFENWords, AppModel.copyInProgressWords] {
            #expect(words.hasSuffix(".") && !words.contains("\u{2014}"))
        }
    }
}
