import FairPlay
import Foundation
import Lichess
import Review
import Rules
import Testing

@testable import BedfordApp

/// Two rows of the open set: 00008 is White to solve in three, 0000H is Black to mate in one.
private let twoRows = """
    PuzzleId,FEN,Moves,Rating,RatingDeviation,Themes
    00008,r6k/pp2r2p/4Rp1Q/3p4/8/1N1P2R1/PqP2bPP/7K b - - 0 24,f2g3 e6e7 b2b1 b3c1 b1c1 h6c1,1819,77,crushing hangingPiece long middlegame
    0000H,r4rk1/pp3ppp/8/2bqp2b/3N4/P2Bn2P/1PPN1P2/R1BQ1RK1 w - - 1 15,d1h5 d5g2,1032,78,mate mateIn1 middlegame oneMove
    """

private func gameStarted() -> LichessEvent {
    let text = """
    {"type":"gameStart","game":{"fullId":"pz0000000001","gameId":"pz000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
    """
    return try! JSONDecoder().decode(LichessEvent.self, from: Data(text.utf8))
}

@MainActor
private func quiet(signedIn: Bool = true, defaults: UserDefaults? = nil) async -> Harness {
    let harness = Harness.make(populated: false, signedIn: signedIn, defaults: defaults)
    harness.model.puzzles.source = { PuzzleSet(text: twoRows) }
    await harness.model.start()
    return harness
}

private func move(_ uci: String) -> Move { Move(uci: uci)! }

@MainActor
private func puzzleRow(_ model: AppModel) -> RailItem? {
    model.railView = .puzzles
    return RailBuilder.sections(model, now: model.clock.now()).first?.items.first
}

@MainActor
@Suite("Puzzles and the lock")
struct PuzzleLockTests {
    @Test("With a game in progress the puzzle opens, nothing is refused, and the row shows the rating")
    func opensBesideAGame() async {
        let harness = Harness.make(populated: true)
        let model = harness.model
        model.puzzles.source = { PuzzleSet(text: twoRows) }
        await model.start()
        let row = puzzleRow(model)
        #expect(row?.title == "Next puzzle" && row?.secondLine == "Rating about 1500" && row?.isDimmed == false)
        #expect(await model.openNextPuzzle() == .opened)
        #expect(model.notice == nil && model.surface == .puzzle("00008"))
        #expect(model.puzzles.state != nil && model.puzzles.run != nil)
    }

    @Test("With no game in progress the puzzle opens, and the row shows the rating")
    func grant() async {
        let harness = await quiet()
        let model = harness.model
        #expect(puzzleRow(model)?.secondLine == "Rating about 1500")
        #expect(await model.openNextPuzzle() == .opened)
        #expect(model.surface == .puzzle("00008"))
        let run = model.puzzles.run
        #expect(run?.phase == .solving)
        let state = model.puzzles.state
        #expect(state?.statusLine == "Your move. Find the best move for White.")
        #expect(state?.actions.map(\.title) == ["Show the answer"])
        #expect(state?.arrival?.move == move("f2g3"))
        #expect(state?.arrival?.before.position == run?.puzzle.record.start)
        #expect(state?.board.movableSide == .white && state?.board.orientation == .white)
        #expect(state?.plyCount == 1)
        #expect(puzzleRow(model)?.isActive == true)
    }

    @Test("Signed out, a puzzle opens, as Watch does")
    func signedOut() async {
        let harness = await quiet(signedIn: false)
        #expect(await harness.model.openNextPuzzle() == .opened)
        #expect(harness.model.puzzles.state != nil)
    }

    @Test("A game that starts leaves the puzzle open, drawn, and still taking moves")
    func stays() async {
        let harness = await quiet()
        let model = harness.model
        #expect(await model.openNextPuzzle() == .opened)
        await model.puzzleMove(move("e6e7"))
        let drawn = model.puzzles.state
        await model.handle(gameStarted())
        #expect(model.surface == .puzzle("00008"))
        #expect(model.puzzles.state == drawn && model.notice == nil)
        await model.puzzleMove(move("b3c1"))
        #expect(model.puzzles.state?.plyCount == 5)
        #expect(puzzleRow(model)?.secondLine == "Rating about 1500")
    }

    @Test("A failed read of the list leaves the puzzle open")
    func unknownLeavesIt() async {
        let harness = await quiet()
        let model = harness.model
        #expect(await model.openNextPuzzle() == .opened)
        await model.tell(.unknown("the last read failed"))
        #expect(model.puzzles.state != nil && model.surface == .puzzle("00008") && model.notice == nil)
    }

    @Test("A puzzle held across 300 seconds stays open and drawn, and asks the list for nothing")
    func heldPastTheDeadline() async {
        let harness = await quiet()
        let model = harness.model
        #expect(await model.openNextPuzzle() == .opened)
        await settle()
        let reads = harness.reads()
        harness.clock.advance(by: .seconds(301))
        for _ in 0..<200 { await Task.yield() }
        #expect(harness.reads() == reads)
        #expect(model.surface == .puzzle("00008") && model.puzzles.state != nil)
    }

    @Test("Opening a game or the overview leaves no puzzle behind")
    func leaving() async {
        let harness = await quiet()
        let model = harness.model
        #expect(await model.openNextPuzzle() == .opened)
        await model.openOverview()
        #expect(model.puzzles.run == nil && model.puzzles.state == nil)
    }

    @Test("Leaving a game against the engine to open a puzzle asks first, and Leave opens it")
    func asksBeforeLeaving() async {
        let harness = await quiet()
        let model = harness.model
        #expect(await model.showEngineGameDemo())
        #expect(await model.openNextPuzzle() == .refused(AskWords.leave))
        #expect(model.leaveAsk && model.puzzles.run == nil)
        await model.leaveGame()
        #expect(model.surface == .puzzle("00008") && model.puzzles.state != nil)
    }
}

@MainActor
@Suite("Solving a puzzle in the app")
struct PuzzleSolveTests {
    @Test("A wrong move stays until it is taken back and counts once, a right move brings the reply, and the last says Solved")
    func solve() async {
        let harness = await quiet()
        let model = harness.model
        #expect(await model.openNextPuzzle() == .opened)
        await model.puzzleMove(move("h6f6"))
        var state = model.puzzles.state
        #expect(state?.statusLine == "Wrong move. This puzzle now counts as missed.")
        #expect(state?.board.placedMove == move("h6f6") && state?.board.movableSide == nil && state?.plyCount == 1)
        #expect(state?.actions.map(\.id) == ["puzzle.takeback", "puzzle.answer"])
        let afterMiss = model.puzzles.rating
        #expect(afterMiss.rating < 1500)
        await model.puzzleMove(move("e6e7"))
        #expect(model.puzzles.state?.board.placedMove == move("h6f6"), "no move while the wrong one stands")
        await model.takeBackPuzzleMove()
        state = model.puzzles.state
        #expect(state?.board.placedMove == nil && state?.board.movableSide == .white)
        #expect(state?.statusLine == "Your move. Find the best move for White.")
        let beat = state?.beat
        await model.puzzleMove(move("h1g1"))
        #expect(model.puzzles.state?.beat != beat)
        #expect(model.puzzles.state?.statusLine == "Wrong move. The miss is already counted.")
        #expect(model.puzzles.rating == afterMiss)
        await model.takeBackPuzzleMove()

        await model.puzzleMove(move("e6e7"))
        state = model.puzzles.state
        #expect(state?.statusLine == "Right move. Find the next one.")
        #expect(state?.arrival?.move == move("b2b1") && state?.arrival?.before.lastMove == move("e6e7"))
        #expect(state?.board.lastMove == move("b2b1") && state?.board.sendState == .idle)
        #expect(state?.moves.count == 2 && state?.plyCount == 3)
        #expect(model.legalDestinations(from: Square(name: "b3")!).contains(Square(name: "c1")!))

        await model.puzzleMove(move("b3c1"))
        await model.puzzleMove(move("h6c1"))
        state = model.puzzles.state
        #expect(state?.statusLine.hasPrefix("Solved. It counts as missed. Rating ") == true)
        #expect(state?.statusLine.contains(", down ") == true)
        #expect(state?.actions.map(\.title) == ["Next puzzle"])
        #expect(state?.isOver == true && state?.board.movableSide == nil && state?.plyCount == 6)
        #expect(state?.top.rating == 1819)
        #expect(model.puzzles.rating == afterMiss)
        #expect(model.legalDestinations(from: Square(name: "c1")!).isEmpty)

        await model.step(.back)
        #expect(model.puzzles.state?.ply == 5 && model.puzzles.state?.board.viewingEarlier == true)
        await model.step(.end)
        #expect(model.puzzles.state?.ply == 6)

        await model.run(.nextPuzzle)
        #expect(model.surface == .puzzle("0000H"))
        #expect(model.puzzles.state?.statusLine == "Your move. Find the best move for Black.")
        #expect(model.puzzles.state?.board.orientation == .black)
    }

    @Test("A clean solve raises the rating, and the rating is kept on this Mac")
    func ratingIsKept() async throws {
        let name = "bedford.puzzle.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let harness = await quiet(defaults: defaults)
        let model = harness.model
        model.puzzles.skipped = ["00008"]
        #expect(await model.openNextPuzzle() == .opened)
        await model.puzzleMove(move("d5g2"))
        #expect(model.puzzles.state?.statusLine.hasPrefix("Solved. Rating ") == true)
        #expect(model.puzzles.state?.statusLine.contains(", up ") == true)
        #expect(model.puzzles.rating.rating > 1500)
        let again = Harness.make(populated: false, defaults: defaults).model
        await again.start()
        #expect(again.puzzles.rating == model.puzzles.rating)
        #expect(again.puzzles.ledger.played == ["0000H"])
        #expect(puzzleRow(again)?.secondLine == "Rating about \(Int(model.puzzles.rating.rating))")
    }

    @Test("Show the answer puts the line on the board, counts as a miss, and offers the next puzzle")
    func answer() async {
        let harness = await quiet()
        let model = harness.model
        #expect(model.command(.puzzleAnswer)?.isAvailable == false)
        #expect(model.command(.nextPuzzle)?.isAvailable == true)
        await model.run(.nextPuzzle)
        #expect(model.command(.puzzleAnswer)?.isAvailable == true)
        #expect(model.command(.stepBack)?.isAvailable == false)
        await model.run(.puzzleAnswer)
        let state = model.puzzles.state
        #expect(state?.statusLine.hasPrefix("The answer. Rating ") == true)
        #expect(state?.statusLine.hasSuffix("The arrows step through it.") == true)
        #expect(state?.actions.map(\.title) == ["Next puzzle"])
        #expect(state?.plyCount == 6 && state?.isOver == true)
        #expect(model.puzzles.rating.rating < 1500)
        #expect(model.command(.puzzleAnswer)?.isAvailable == false)
        #expect(model.command(.stepBack)?.isAvailable == true)
    }

    @Test("Next puzzle passes over an unfinished puzzle without a result and does not hand it back")
    func skipping() async {
        let harness = await quiet()
        let model = harness.model
        await model.run(.nextPuzzle)
        await model.run(.nextPuzzle)
        #expect(model.surface == .puzzle("0000H"))
        #expect(model.puzzles.rating == .start)
    }

    @Test("The bundled set opens a puzzle near 1500 for a new player")
    func bundled() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(await harness.model.openNextPuzzle() == .opened)
        let rating = harness.model.puzzles.run?.puzzle.rating ?? 0
        #expect(abs(rating - 1500) <= 5)
    }
}

@MainActor
@Suite("A puzzle on the stage")
struct PuzzleStageTests {
    @Test("The status line carries the words and the word button, Moves lists the line, and the board takes the solver's move")
    func drawn() async {
        let rig = await StageRig(populated: false)
        let model = rig.model
        model.puzzles.source = { PuzzleSet(text: twoRows) }
        #expect(await model.openNextPuzzle() == .opened)
        rig.stage.sync()
        rig.stage.boardView.advance(by: 2)
        #expect(!rig.stage.boardView.isHidden && !rig.stage.statusLine.isHidden)
        #expect(rig.stage.statusLine.content.text == "Your move. Find the best move for White.")
        #expect(rig.stage.statusLine.buttons.map(\.title) == ["Show the answer"])
        #expect(rig.stage.boardView.model.position == model.puzzles.state?.board.position)
        #expect(rig.stage.board(rig.stage.boardView, legalDestinationsFrom: Square(name: "e6")!).contains(Square(name: "e7")!))

        rig.stage.board(rig.stage.boardView, didMake: move("e6e7"), dragged: false)
        #expect(await eventually { model.puzzles.state?.plyCount == 3 })
        rig.stage.sync()
        rig.stage.boardView.advance(by: 2)
        #expect(rig.stage.statusLine.content.text == "Right move. Find the next one.")
        #expect(rig.stage.boardView.model.position == model.puzzles.state?.board.position)
        rig.stage.record.refresh()
        #expect(rig.stage.record.headerLabel == "Puzzle")
        #expect(rig.stage.record.currentPly == 3)

        rig.stage.statusAction("puzzle.answer")
        #expect(await eventually { model.puzzles.state?.isOver == true })
        rig.stage.sync()
        #expect(rig.stage.statusLine.buttons.map(\.title) == ["Next puzzle"])
        rig.stage.statusAction("puzzle.next")
        #expect(await eventually { model.surface == .puzzle("0000H") })
    }
}
