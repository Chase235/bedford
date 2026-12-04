import FairPlay
import Foundation
import Lichess
import Review
import Rules
import Testing

@testable import BedfordApp

private let rows = """
    PuzzleId,FEN,Moves,Rating,RatingDeviation,Themes
    00008,r6k/pp2r2p/4Rp1Q/3p4/8/1N1P2R1/PqP2bPP/7K b - - 0 24,f2g3 e6e7 b2b1 b3c1 b1c1 h6c1,1819,77,crushing hangingPiece long middlegame
    0000H,r4rk1/pp3ppp/8/2bqp2b/3N4/P2Bn2P/1PPN1P2/R1BQ1RK1 w - - 1 15,d1h5 d5g2,1032,78,mate mateIn1 middlegame oneMove
    """

@MainActor
@Suite("Words that explain the lock")
struct LockWordsTests {
    @Test("A refusal for a game in progress gives the reason, and a stale list names the menu item from the table")
    func reasons() {
        let words = Words.refusal(.gameInProgress, closing: "Review")
        #expect(words == "Review is closed while any of your games is in progress. It opens when none are. This keeps outside help away from your games.")
        let stale = Words.refusal(.stale, closing: "Review")
        #expect(stale.contains("Cmd-R") && stale.contains(CommandID.readList.title))
        #expect(Words.failure(LichessError.transport("x")).contains(CommandID.readList.title))
    }

    @Test("During a game a typed query finds the closed commands, dimmed, and Return on one does nothing")
    func palette() async {
        let harness = Harness.make(populated: true)
        await harness.model.start()
        let entries = harness.model.paletteEntries()
        let closed = entries.filter(\.isClosed).map(\.id)
        #expect(Set(closed) == Set(AppModel.lockClosedCommands))
        #expect(entries.filter(\.isClosed).allSatisfy { $0.detail == "Closed while a game is in progress" && $0.shortcut == nil })
        var list = PaletteList(entries: entries)
        #expect(!list.rows.contains { $0.entry.isClosed })
        list.query = "evaluate"
        #expect(list.selected?.entry.id == .evaluate && list.selected?.entry.isClosed == true)
        list.query = "closed"
        #expect(list.rows.isEmpty)
    }

    @Test("Return on a closed row runs nothing")
    func returnDoes() async throws {
        let harness = Harness.make(populated: true)
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.palette)
        let card = try #require(stage.overlays.card as? PaletteCard)
        var ran: CommandID?
        card.onRun = { ran = $0 }
        card.type("analyse")
        #expect(card.list.selected?.entry.isClosed == true)
        card.commit()
        #expect(ran == nil)
    }

    @Test("With no game in progress nothing is offered as closed, and the menu has no tip")
    func quiet() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(!harness.model.paletteEntries().contains { $0.isClosed })
        #expect(harness.model.lockClosedWords(.evaluate) == nil)
    }

    @Test("The menu tip is the same words, and only for the lock's commands")
    func tip() async {
        let harness = Harness.make(populated: true)
        await harness.model.start()
        #expect(harness.model.lockClosedWords(.evaluate) == Words.closedInGame)
        #expect(harness.model.lockClosedWords(.stepBack) == nil)
    }
}

@MainActor
@Suite("Puzzle words")
struct PuzzleWordsTests {
    private func quietModel() async -> AppModel {
        let harness = Harness.make(populated: false)
        harness.model.puzzles.source = { PuzzleSet(text: rows) }
        await harness.model.start()
        return harness.model
    }

    @Test("The first wrong move says the puzzle counts as missed, the next does not repeat it")
    func wrong() async {
        let model = await quietModel()
        #expect(await model.openNextPuzzle() == .opened)
        await model.puzzleMove(Move(uci: "h6f6")!)
        #expect(model.puzzles.state?.statusLine == "Wrong move. This puzzle now counts as missed.")
        await model.takeBackPuzzleMove()
        await model.puzzleMove(Move(uci: "h1g1")!)
        #expect(model.puzzles.state?.statusLine == "Wrong move. The miss is already counted.")
    }

    @Test("Show the answer says it counts as missed")
    func answer() async {
        let model = await quietModel()
        #expect(await model.openNextPuzzle() == .opened)
        await model.showPuzzleAnswer()
        let line = model.puzzles.state?.statusLine ?? ""
        #expect(line.hasPrefix("The answer. Rating ") && line.contains(", down ") && line.hasSuffix("The arrows step through it."))
    }

    @Test("Next puzzle on an unsolved puzzle says Skipped once")
    func skipped() async {
        let model = await quietModel()
        #expect(await model.openNextPuzzle() == .opened)
        #expect(model.puzzles.state?.statusLine.hasPrefix("Skipped.") != true)
        #expect(await model.openNextPuzzle() == .opened)
        #expect(model.puzzles.state?.statusLine.hasPrefix("Skipped.") == true)
        await model.showPuzzleAnswer()
        #expect(await model.openNextPuzzle() != nil)
        #expect(model.puzzles.state?.statusLine.hasPrefix("Skipped.") != true)
    }
}

@MainActor
@Suite("The signed-out card in words")
struct SignedOutWordsTests {
    private func card() async -> (SignedOutView, AppModel) {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        let view = SignedOutView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 640, height: 480))
        return (view, harness.model)
    }

    @Test("The first lines say what Lichess is, and the card names the palette key")
    func lines() async {
        let (view, _) = await card()
        #expect(SignedOutView.intro == "Bedford plays on Lichess, a free chess site. If you have no account, make one at lichess.org first.")
        #expect(SignedOutView.paletteLine == "Shift-Cmd-P opens the Command Palette.")
        let spoken = view.spoken
        #expect(spoken.contains(SignedOutView.intro) && spoken.contains(SignedOutView.keychain) && spoken.hasSuffix(SignedOutView.paletteLine))
        #expect(view.accessibilityValue() as? String == spoken)
    }

    @Test("A notice is spoken first and announced once when it changes")
    func notice() async {
        let (view, model) = await card()
        model.session = .signedOut(notice: "Your Lichess sign-in has ended. Sign in again.")
        view.refresh()
        view.layoutSubtreeIfNeeded()
        #expect(view.announced == ["Your Lichess sign-in has ended. Sign in again."])
        #expect(view.spoken.hasPrefix("Your Lichess sign-in has ended."))
        view.refresh()
        #expect(view.announced.count == 1)
    }

    @Test("A cancelled sign-in is announced and shows no notice")
    func cancelled() async {
        let (view, model) = await card()
        model.session = .signingIn
        view.refresh()
        model.session = .signedOut(notice: nil)
        view.refresh()
        #expect(view.announced == [SignedOutView.cancelled])
        #expect(view.notice == nil)
    }
}

@MainActor
@Suite("The empty overview in words")
struct EmptyOverviewWordsTests {
    @Test("Signed in with no games the overview says so, names the palette key, and offers New game")
    func empty() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        guard case .message(let message) = RailBuilder.overview(harness.model, now: harness.now) else {
            Issue.record("expected a message")
            return
        }
        #expect(message.title == "No games in progress")
        #expect(message.note == nil)
        #expect(message.hint == "Shift-Cmd-P opens the Command Palette.")
        #expect(message.actions.map(\.action) == [.newGame])
    }

    @Test("The overview speaks the hint")
    func spoken() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        let panel = OverviewPanel(model: harness.model)
        _ = panel.still(size: CGSize(width: 600, height: 400), scale: 1, appearance: .graphite)
        #expect((panel.accessibilityValue() as? String)?.hasSuffix("Shift-Cmd-P opens the Command Palette.") == true)
    }
}

@MainActor
@Suite("Keep in the foot and the Review hint")
struct KeepFootTests {
    @Test("Keep sits beside Copy game in Watch at every sidebar width, clear of Play, and reads Kept once kept")
    func keep() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openWatch(id: "b-plain") == .opened)
        var plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        plan.keep = model.keepState
        #expect(plan.keep == false && plan.keepsGame)
        for width in [200.0, 218, 277, 320] {
            let foot = RecordFootView(frame: .zero)
            foot.apply(plan)
            foot.frame = CGRect(x: 0, y: 0, width: width, height: foot.height(forWidth: width))
            foot.layoutSubtreeIfNeeded()
            let buttons = [foot.transportButton, foot.keepGame, foot.copyGame]
            #expect(!foot.keepGame.isHidden && foot.keepGame.title == "Keep", "at \(width)")
            #expect(foot.focusStops.contains { $0 === foot.keepGame })
            for button in buttons {
                #expect(button.frame.minX >= 0 && button.frame.maxX <= width && button.frame.maxY <= foot.bounds.height, "at \(width)")
            }
            #expect(!foot.keepGame.frame.intersects(foot.copyGame.frame))
            #expect(!foot.keepGame.frame.intersects(foot.transportButton.frame))
            #expect(!foot.copyGame.frame.intersects(foot.transportButton.frame))
        }
        let foot = RecordFootView(frame: .zero)
        foot.onKeepGame = { Task { await model.run(.keepGame) } }
        foot.apply(plan)
        foot.keepGame.onPress?()
        try await Task.sleep(for: .milliseconds(100))
        plan.keep = model.keepState
        foot.apply(plan)
        #expect(plan.keep == true && foot.keepGame.title == "Kept")
        #expect(foot.keepGame.accessibilityLabel() == "Stop keeping this game")
    }

    @Test("A game of the player's own has no Keep, and Return to the overview has none")
    func absent() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(model.keepState == nil)
        #expect(await model.openReview(of: "df01legl") == .opened)
        #expect(model.keepState == nil)
        let foot = RecordFootView(frame: .zero)
        foot.apply(RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay))
        #expect(foot.keepGame.isHidden)
    }

    @Test("Review carries one faint line, longer once marks exist, and a compact foot drops it")
    func hint() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        var plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        #expect(plan.reviewHint == "Arrows step.")
        var depth = plan.depth ?? ReviewDepthState()
        depth.markedPlies = [4]
        plan.depth = depth
        #expect(plan.reviewHint == "Arrows step. Option-Arrows jump to a mistake.")
        let foot = RecordFootView(frame: .zero)
        foot.apply(plan)
        let full = foot.height(forWidth: 260)
        foot.isCompact = true
        #expect(foot.height(forWidth: 260) < full)
        let watch = RecordFootPlan(mode: .watch)
        #expect(watch.reviewHint == nil)
    }
}

@MainActor
@Suite("Keep in a short foot")
struct KeepShortFootTests {
    @Test("A compact Watch foot keeps Keep on the first row where it fits and lets Copy game wait, so nothing is cut")
    func compact() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openWatch(id: "b-plain") == .opened)
        var plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        plan.keep = model.keepState
        let foot = RecordFootView(frame: .zero)
        foot.apply(plan)
        foot.isCompact = true
        foot.frame = CGRect(x: 0, y: 0, width: 200, height: foot.height(forWidth: 200))
        foot.layoutSubtreeIfNeeded()
        #expect(!foot.keepGame.isHidden && foot.copyGame.isHidden)
        #expect(foot.keepGame.frame.minY == foot.transportButton.frame.minY)
        #expect(!foot.keepGame.frame.intersects(foot.transportButton.frame))
        #expect(!foot.focusStops.contains { $0 === foot.copyGame })
        foot.isCompact = false
        foot.frame = CGRect(x: 0, y: 0, width: 200, height: foot.height(forWidth: 200))
        foot.layoutSubtreeIfNeeded()
        #expect(!foot.keepGame.isHidden && !foot.copyGame.isHidden)
    }
}
