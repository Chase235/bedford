import AppKit
import Design
import Foundation
import Game
import Review
import Rules
import Testing

@testable import BedfordApp

private let twoRows = """
    PuzzleId,FEN,Moves,Rating,RatingDeviation,Themes
    00008,r6k/pp2r2p/4Rp1Q/3p4/8/1N1P2R1/PqP2bPP/7K b - - 0 24,f2g3 e6e7 b2b1 b3c1 b1c1 h6c1,1819,77,crushing hangingPiece long middlegame
    0000H,r4rk1/pp3ppp/8/2bqp2b/3N4/P2Bn2P/1PPN1P2/R1BQ1RK1 w - - 1 15,d1h5 d5g2,1032,78,mate mateIn1 middlegame oneMove
    """

private func draws(_ rig: StageRig) -> Int { rig.harness.transport.requests.filter { $0.contains("/draw/") }.count }
private func takebacks(_ rig: StageRig) -> Int { rig.harness.transport.requests.filter { $0.contains("/takeback/") }.count }

@MainActor
@Suite("Escape shows all games")
struct EscapeOverviewTests {
    @Test("With nothing to let go in a game, Escape shows all games")
    func nothingHeld() async {
        let rig = await StageRig(open: "dm0rapid")
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.surface == .overview })
    }

    @Test("Typed letters, a placed move, a question and an overlay each keep the game and take the Escape")
    func olderDuties() async throws {
        let rig = await StageRig(open: "dm0rapid")
        rig.model.type("Nf")
        rig.stage.handleEscape()
        await settle()
        #expect(rig.model.play?.typed.isEmpty == true)
        #expect(rig.model.surface == .game("dm0rapid"))

        await rig.stage.run(.resign)
        rig.stage.handleEscape()
        await settle()
        #expect(rig.stage.pendingAsk == nil)
        #expect(rig.model.surface == .game("dm0rapid"))

        rig.stage.overlays.present(.settings)
        #expect(rig.stage.overlayIsOpen)
        rig.stage.handleEscape()
        await settle()
        #expect(rig.model.surface == .game("dm0rapid"))
    }

    @Test("A placed move is taken back by Escape and the game stays, and the next Escape shows all games")
    func placedMove() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.model.place(try #require(Move(uci: "d1d2")))
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.play?.board.placedMove == nil })
        #expect(rig.model.surface == .game("dm1lowtm"))
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.surface == .overview })
    }

    @Test("In Watch, Escape shows all games")
    func watch() async {
        let rig = await StageRig(populated: false, watch: "a-timed")
        #expect(rig.model.surface == .watch("a-timed"))
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.surface == .overview })
    }

    @Test("In Review, Escape shows all games, from the board and from the stage's own key handler")
    func review() async {
        let rig = await StageRig(populated: false, review: "df01legl")
        #expect(rig.model.surface == .review("df01legl"))
        #expect(rig.stage.handle(key: 53, flags: [], characters: nil, isRepeat: false, down: true))
        #expect(await eventually { rig.model.surface == .overview })
    }

    @Test("In a puzzle, Escape shows all games")
    func puzzle() async {
        let rig = await StageRig(populated: false)
        rig.model.puzzles.source = { PuzzleSet(text: twoRows) }
        #expect(await rig.model.openNextPuzzle() == .opened)
        rig.stage.sync()
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.surface == .overview })
    }

    @Test("A hand on the board keeps the Escape, and the board is let go first")
    func boardHolds() async throws {
        let rig = await StageRig(open: "dm0rapid")
        #expect(!rig.stage.boardView.isHolding)
        let board = rig.stage.boardView
        let position = board.model.position
        let square = try #require(Square.all.first { sq in
            position.piece(at: sq)?.side == board.model.movableSide && !position.legalMoves(from: sq).isEmpty
        })
        let rect = board.squareFrame(square)
        board.pointerDown(at: CGPoint(x: rect.midX, y: rect.midY), time: 0)
        board.pointerUp(at: CGPoint(x: rect.midX, y: rect.midY), time: 0.05)
        #expect(board.isHolding)
        rig.stage.handleEscape()
        await settle()
        #expect(!rig.stage.boardView.isHolding)
        #expect(rig.model.surface == .game("dm0rapid"))
    }
}

@MainActor
@Suite("Beta moves by pointer")
struct BetaPointerTests {
    @Test("With a placed move under the line, the status line holds Send with the move and Take back all")
    func buttons() async throws {
        let rig = await StageRig()
        #expect(await SnapshotTryLine.arrange(rig.model))
        rig.stage.sync()
        let content = rig.stage.statusLine.content
        #expect(content.actions.map(\.title) == ["Send 8. Qd2", "Take back all"])
        #expect(content.text == "8. Qd2 is placed, with 2 beta moves after it. Return sends it. Escape takes back 8. Qd2 and clears the beta moves.")
        #expect(rig.model.play?.actions.first { $0.kind == .clearLine }?.title == "Take back all")
        let foot = RecordFootPlan.make(surface: rig.model.surface, play: rig.model.play, replay: nil)
        #expect(!foot.actions.contains { $0.kind == .clearLine || $0.kind == .send })
    }

    @Test("Pressing Take back all clears the line and the placed move under it, as Escape does")
    func pressClears() async throws {
        let rig = await StageRig()
        #expect(await SnapshotTryLine.arrange(rig.model))
        rig.stage.sync()
        rig.stage.statusAction("clearLine")
        #expect(await eventually { rig.model.play?.tried == nil && rig.model.play?.board.placedMove == nil })
        #expect(rig.model.surface == .game("dm1lowtm"))
    }

    @Test("A line with no placed move under it offers Clear beta, and the words say Escape clears it")
    func noPlacedMove() async throws {
        let rig = await StageRig(populated: false)
        #expect(await rig.model.openLocalGame())
        #expect(await eventually { rig.model.play != nil })
        rig.model.startTriedLine()
        await rig.model.place(try #require(Move(uci: "e2e4")))
        #expect(await eventually { rig.model.play?.tried?.count == 1 })
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.actions.map(\.title) == ["Clear beta"])
        #expect(rig.stage.statusLine.content.text == "1 beta move. Escape clears it.")
        rig.stage.statusAction("clearLine")
        #expect(await eventually { rig.model.play?.tried == nil })
    }

    @Test("The words name the placed move under a line")
    func words() {
        #expect(TryLineWords.status(count: 3, sends: "8. Qd2", placedBelow: true)
            == "8. Qd2 is placed, with 2 beta moves after it. Return sends it. Escape takes back 8. Qd2 and clears the beta moves.")
        #expect(TryLineWords.status(count: 2, sends: "8. Qd2", placedBelow: true)
            == "8. Qd2 is placed, with 1 beta move after it. Return sends it. Escape takes back 8. Qd2 and clears the beta moves.")
        #expect(TryLineWords.status(count: 3, sends: "8. Qd2", placedBelow: false)
            == "3 beta moves. Return sends 8. Qd2. Escape clears them.")
    }
}

@MainActor
@Suite("Looking back")
struct LookingBackTests {
    @Test("While an earlier move of a game in progress shows, Back to now steps to the end, and it is there only then")
    func backToNow() async {
        let rig = await StageRig(open: "dm0rapid")
        #expect(rig.stage.statusLine.content.actions.isEmpty)
        await rig.model.step(.back)
        rig.stage.sync()
        let content = rig.stage.statusLine.content
        #expect(content.actions.map(\.title) == ["Back to now"])
        #expect(content.text.hasSuffix("Down or Back to now returns."))
        rig.stage.statusAction("back.now")
        #expect(await eventually { rig.model.play?.isViewingEarlier == false })
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.actions.isEmpty)
    }

    @Test("A finished game looked back at has no button and does not name one")
    func finished() async {
        let rig = await StageRig(open: "dm0rapid")
        await rig.model.perform(.resign)
        #expect(await eventually { rig.model.play?.result != nil })
        await rig.model.step(.back)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.actions.isEmpty)
        #expect(rig.stage.statusLine.content.text.hasSuffix("Down returns."))
    }
}

@MainActor
@Suite("A refused move says so")
struct RefusedLineTests {
    @Test("One line, no square and no reason, cleared by the next press")
    func line() async {
        let rig = await StageRig(open: "dm0rapid")
        rig.stage.boardDidRefuseMove(rig.stage.boardView)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "That is not a legal move.")
        rig.stage.boardDidPress(rig.stage.boardView)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Your move")
    }

    @Test("Typing, a command or a step also clears it, and a game that is not in play never shows it")
    func clears() async {
        let rig = await StageRig(open: "dm0rapid")
        rig.stage.boardDidRefuseMove(rig.stage.boardView)
        await rig.stage.run(.flipBoard)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Your move")
        rig.stage.boardDidRefuseMove(rig.stage.boardView)
        rig.model.type("N")
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text != "That is not a legal move.")
        rig.model.clearTyped()
        await rig.model.step(.back)
        rig.model.moveRefused()
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text != "That is not a legal move.")
    }

    @Test("The model's refusal names no square and offers no move")
    func nothingNamed() {
        #expect(AskWords.notLegal == "That is not a legal move.")
        #expect(AskWords.notLegal.allSatisfy { !$0.isNumber })
    }
}

@MainActor
@Suite("Questions before what cannot be undone")
struct AskBeforeTests {
    @Test("A draw offer asks, Offer sends it and Cancel sends nothing")
    func draw() async throws {
        let rig = await StageRig(open: "dm0rapid")
        let name = try #require(rig.model.opponentName)
        await rig.stage.run(.offerDraw)
        rig.stage.sync()
        let content = rig.stage.statusLine.content
        #expect(content.text == "Offer a draw to \(name)?")
        #expect(content.actions.map(\.title) == ["Offer", "Cancel"])
        #expect(content.actions.allSatisfy { $0.hold == nil })
        await settle()
        #expect(draws(rig) == 0)
        rig.stage.statusAction("ask.cancel")
        await settle()
        #expect(draws(rig) == 0 && rig.stage.statusLine.content.actions.isEmpty)

        await rig.stage.run(.offerDraw)
        rig.stage.sync()
        rig.stage.statusAction("ask.confirm")
        #expect(await eventually { draws(rig) == 1 })
    }

    @Test("A takeback request asks first, with Ask and Cancel")
    func takeback() async {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.stage.run(.askTakeback)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Ask Marit for a takeback?")
        #expect(rig.stage.statusLine.content.actions.map(\.title) == ["Ask", "Cancel"])
        await settle()
        #expect(takebacks(rig) == 0)
        rig.stage.statusAction("ask.confirm")
        #expect(await eventually { takebacks(rig) == 1 })
    }

    @Test("The palette's command and the foot of Moves reach the same question")
    func everyRoute() async {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.model.run(.offerDraw)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Offer a draw to Marit?")
        rig.stage.handleEscape()
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.actions.isEmpty)
        rig.stage.record.foot.onAction?(.askTakeback)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Ask Marit for a takeback?")
        await settle()
        #expect(takebacks(rig) == 0 && draws(rig) == 0)
    }

    @Test("Resign still asks with a hold")
    func resignHolds() async {
        let rig = await StageRig(open: "dm0rapid")
        await rig.stage.run(.resign)
        #expect(rig.stage.statusLine.content.actions.first?.hold == Motion.hold)
    }

    @Test("Leaving a game against the engine with a move in it asks, and Stay keeps it")
    func leaveStay() async {
        let rig = await StageRig(populated: false)
        #expect(await rig.model.showEngineGameDemo())
        rig.stage.sync()
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.leaveAsk })
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Leave this game against the engine? It is not kept.")
        #expect(rig.stage.statusLine.content.actions.map(\.title) == ["Leave", "Stay"])
        rig.stage.statusAction("leave.cancel")
        #expect(!rig.model.leaveAsk)
        #expect(rig.model.play?.plyCount == 6 && rig.model.surface != .overview)
        rig.stage.sync()
        rig.stage.handleEscape()
        #expect(await eventually { rig.model.leaveAsk })
        rig.stage.handleEscape()
        #expect(!rig.model.leaveAsk && rig.model.play != nil)
    }

    @Test("Leave closes it, and what asked goes on: a new game, the overview")
    func leaveGoes() async {
        let rig = await StageRig(populated: false)
        #expect(await rig.model.showEngineGameDemo())
        await rig.model.run(.openOverview)
        #expect(rig.model.leaveAsk && rig.model.surface != .overview)
        rig.stage.statusAction("leave.confirm")
        #expect(await eventually { rig.model.surface == .overview })
        #expect(!rig.model.leaveAsk)

        #expect(await rig.model.showEngineGameDemo())
        #expect(await rig.model.openLocalGame())
        #expect(rig.model.leaveAsk && rig.model.play?.kind != .local)
        await rig.model.leaveGame()
        #expect(await eventually { rig.model.play?.kind == .local && rig.model.play?.plyCount == 0 })
    }

    @Test("A game against the engine with no move closes in silence, and a game of two on this Mac does too")
    func untouched() async {
        let rig = await StageRig(populated: false)
        #expect(await rig.model.openEngineGame(level: 3, side: .white) == nil)
        #expect(await eventually { rig.model.play != nil })
        await rig.model.run(.openOverview)
        #expect(!rig.model.leaveAsk && rig.model.surface == .overview)

        #expect(await rig.model.openLocalGame())
        #expect(await eventually { rig.model.play != nil })
        await rig.model.place(Move(uci: "e2e4")!)
        #expect(await eventually { rig.model.play?.plyCount == 1 })
        await rig.model.run(.openOverview)
        #expect(!rig.model.leaveAsk && rig.model.surface == .overview)
    }
}

@MainActor
@Suite("Quitting with a placed move")
struct QuitTests {
    @Test("The first Cmd-Q says the move is placed, and the next one quits")
    func twice() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        #expect(rig.model.shouldQuit())
        await rig.model.place(try #require(Move(uci: "d1d2")))
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        #expect(!rig.model.shouldQuit())
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Qd2 is placed, not sent. Return sends it. Cmd-Q again quits.")
        #expect(rig.model.shouldQuit())
    }

    @Test("A press between the two asks again, and a game looked back at is brought forward to show the line")
    func pressBetween() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.model.place(try #require(Move(uci: "d1d2")))
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        #expect(!rig.model.shouldQuit())
        rig.model.dismissNote()
        #expect(!rig.model.shouldQuit())
        await rig.model.step(.back)
        #expect(!rig.model.shouldQuit())
        #expect(rig.model.play?.isViewingEarlier == false)
    }

    @Test("A move that was sent, or none, quits at once")
    func nothingToLose() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.model.place(try #require(Move(uci: "d1d2")))
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        await rig.model.sendPlaced()
        #expect(await eventually { rig.model.play?.board.placedMove == nil })
        #expect(rig.model.shouldQuit())
        await rig.model.closeGame()
        #expect(rig.model.shouldQuit())
    }
}

@MainActor
@Suite("One line that goes with the next press")
struct TransientNoteTests {
    @Test("A failed send's note clears on the next press on the board, and on the next action")
    func note() async {
        let rig = await StageRig(open: "dm0rapid")
        rig.model.say("The move could not be sent.")
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "The move could not be sent.")
        rig.stage.boardDidPress(rig.stage.boardView)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Your move")
        #expect(rig.model.notice == nil)

        rig.model.say("The offer was refused.")
        await rig.stage.run(.flipBoard)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == "Your move")

        rig.model.say("Again.")
        await rig.model.perform(.offerDraw)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text != "Again.")
    }

    @Test("A note that is not transient stays through a press")
    func others() async {
        let rig = await StageRig(open: "dm1lowtm")
        rig.model.startTriedLine()
        rig.stage.sync()
        let how = rig.stage.statusLine.content.text
        #expect(how == TryLineWords.how)
        rig.stage.boardDidPress(rig.stage.boardView)
        rig.stage.sync()
        #expect(rig.stage.statusLine.content.text == how)
    }
}

@MainActor
@Suite("Status line buttons")
struct ButtonHitTests {
    @Test("The button is 28 points to press and the plate is drawn at 22, inside a strip that did not grow")
    func hit() async {
        let rig = await StageRig(open: "dm0rapid")
        let before = rig.stage.geometry.bottomStrip.height
        await rig.stage.run(.resign)
        let button = rig.stage.statusLine.buttons[0]
        #expect(button.frame.height == StageMetrics.buttonHitHeight)
        #expect(StageMetrics.buttonHitHeight == 28 && StageMetrics.buttonHeight == 22)
        #expect(rig.stage.statusLine.bounds.contains(button.frame))
        #expect(rig.stage.geometry.bottomStrip.height == before)
    }

    @Test("A press in the pad above and below the plate reaches the button")
    func pad() {
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 48))
        let button = StageButton(title: "Offer")
        button.frame = CGRect(x: 10, y: 10, width: 80, height: 28)
        host.addSubview(button)
        #expect(host.hitTest(CGPoint(x: 40, y: 12)) === button)
        #expect(host.hitTest(CGPoint(x: 40, y: 36)) === button)
        #expect(host.hitTest(CGPoint(x: 40, y: 8)) == nil || host.hitTest(CGPoint(x: 40, y: 8)) === host)
    }
}
