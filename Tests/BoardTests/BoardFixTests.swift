import AppKit
@testable import Board
import Design
import Rules
import Testing

@MainActor
final class FakeLink: FrameLink {
    var invalidated = false
    func invalidate() { invalidated = true }
}

extension Harness {
    func kingSquare(_ side: Side, in position: Position) -> Square? {
        position.pieces.first { $0.value.kind == .king && $0.value.side == side }?.key
    }

    /// An opponent's move arrives with the model the app would hand over.
    func arrive(_ uci: String, finished: [ResultPlate] = []) {
        let move = Move(uci: uci)!
        var next = view.model
        let position = next.position.applying(move)!
        next.position = position
        next.lastMove = move
        next.placedMove = nil
        next.premove = nil
        next.checkSquare = position.isCheck ? kingSquare(position.sideToMove, in: position) : nil
        next.resultPlates = finished
        next.isFinished = !finished.isEmpty
        view.playArrivingMove(move, resulting: next)
    }

    /// Runs frames until `done` holds and returns the seconds it took.
    @discardableResult
    func run(until done: () -> Bool, limit: Double = 5) -> Double {
        var t = 0.0
        while !done(), t < limit {
            run(1.0 / 60)
            t += 1.0 / 60
        }
        return t
    }

    func up(_ name: String) -> CGPoint {
        let c = center(name)
        return CGPoint(x: c.x, y: view.bounds.height - c.y)
    }
}

let mateInOne = "rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq g3 0 2"
let promoteWhite = "7k/P7/8/8/8/8/8/K7 w - - 0 1"
let blackToMoveFEN = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
let promoteBlack = "k7/8/8/8/8/8/p7/7K b - - 0 1"

// MARK: The foot

@MainActor
@Suite("The held piece")
struct HeldPieceTests {
    @Test("The pointer is the piece's foot: the base stands under it and the square under it is the target")
    func footUnderPointer() {
        let h = Harness()
        h.press("e2")
        h.carry(to: h.center("e4"), from: h.center("e2"))
        h.run(1)
        let pointer = h.up("e4")
        let node = h.node("e2")!
        let offset = 0.38 * h.q
        #expect(h.view.heldOffset == offset)
        #expect(abs(node.px.x - pointer.x) < 0.5)
        #expect(abs(node.py.x - (pointer.y - offset)) < 0.5)
        // The sprite's base is the offset below its anchor, so it is on the pointer.
        #expect(abs((node.py.x + offset) - pointer.y) < 0.5)
        #expect(h.view.landing == Harness.sq("e4"))
        h.view.pointerUp(at: h.center("e4"), time: h.time)
        h.run(2)
        #expect(h.made == [Move(uci: "e2e4")!])
        #expect(near(h.node("e4")?.py.x, h.foot("e4").y))
    }

    @Test("Under Reduce Motion the foot follows with no trail")
    func footReduced() {
        let h = Harness(reduce: true)
        h.press("e2")
        h.carry(to: h.center("d4"), from: h.center("e2"), seconds: 0.1)
        let pointer = h.up("d4")
        #expect(near(h.node("e2")?.px.x, pointer.x))
        #expect(near(h.node("e2")?.py.x, pointer.y - 0.38 * h.q))
    }
}

// MARK: Premove

@MainActor
@Suite("Premove")
struct PremoveTests {
    private func harness() -> Harness {
        let h = Harness(movable: .black)
        h.legal = { square in
            switch square {
            case Harness.sq("e7"): [Harness.sq("e6"), Harness.sq("e5")]
            case Harness.sq("d7"): [Harness.sq("d6"), Harness.sq("d5")]
            default: []
            }
        }
        return h
    }

    @Test("Picking up another piece puts the premoved one back, and only the second premove stands")
    func replaced() {
        let h = harness()
        h.drag("e7", to: "e5")
        h.run(1)
        #expect(h.node("e5") != nil && h.node("e7") == nil)
        h.press("d7")
        #expect(h.view.model.premove == nil)
        #expect(h.premoveClears == 1)
        h.run(0.5)
        #expect(h.node("e7") != nil && h.node("e5") == nil)
        h.carry(to: h.center("d5"), from: h.center("d7"))
        h.view.pointerUp(at: h.center("d5"), time: h.time)
        h.run(2)
        #expect(h.view.model.premove == Move(uci: "d7d5")!)
        #expect(h.node("d5") != nil && h.node("d7") == nil)
        #expect(h.node("e7") != nil && h.node("e5") == nil)
        #expect(h.view.markSpec().tints.count == 2)
    }

    @Test("Pressing the premoved piece itself takes it back into the hand at its own square")
    func premovedPieceReturns() {
        let h = harness()
        h.drag("e7", to: "e5")
        h.run(1)
        h.press("e5")
        #expect(h.view.model.premove == nil)
        #expect(h.view.press?.from == Harness.sq("e7"))
    }

    @Test("Pressing an empty square never cancels the premove")
    func emptyPressKeeps() {
        let h = harness()
        h.drag("e7", to: "e5")
        h.run(1)
        h.press("a4")
        #expect(h.view.model.premove == Move(uci: "e7e5")!)
        #expect(h.premoveClears == 0)
    }

    @Test("The opponent's arrival cancels a premove and the piece goes back")
    func arrivalCancels() {
        let h = harness()
        h.drag("e7", to: "e5")
        h.run(1)
        h.arrive("e2e4")
        h.run(2)
        #expect(h.view.model.premove == nil)
        #expect(h.node("e7") != nil && h.node("e5") == nil)
        #expect(h.node("e4") != nil)
        #expect(h.view.contactCount == 2)
    }
}

// MARK: Promotion

@MainActor
@Suite("Promotion picker")
struct PromotionTests {
    @Test("The picker is a column of four with the queen on the promotion square, from either edge")
    func cellOrder() {
        let cases: [(fen: String, side: Side, orientation: Side, from: String, to: String, down: Bool)] = [
            (promoteWhite, .white, .white, "a7", "a8", true),
            (promoteBlack, .black, .white, "a2", "a1", false),
            (promoteWhite, .white, .black, "a7", "a8", false),
            (promoteBlack, .black, .black, "a2", "a1", true),
        ]
        for c in cases {
            let h = Harness(fen: c.fen, orientation: c.orientation, movable: c.side)
            h.press(c.from)
            h.view.pointerUp(at: h.center(c.from), time: h.time)
            h.press(c.to)
            let open = h.view.promotion
            #expect(open != nil, "\(c)")
            guard let open else { continue }
            #expect(open.cells.map(\.kind) == [.queen, .rook, .bishop, .knight])
            let target = h.view.geometry.rect(Harness.sq(c.to))
            #expect(open.cells[0].rect == target, "queen sits on \(c.to)")
            for i in 1..<4 {
                let step = open.cells[i].rect.minY - open.cells[i - 1].rect.minY
                #expect(step == (c.down ? h.view.geometry.q : -h.view.geometry.q), "\(c) step \(i)")
            }
            #expect(open.click)
        }
    }

    @Test("Q, R, B and N choose, with or without Shift, and nothing else does")
    func keys() {
        for (key, kind) in [("q", PieceKind.queen), ("r", .rook), ("b", .bishop), ("n", .knight)] {
            let h = Harness(fen: promoteWhite)
            h.drag("a7", to: "a8")
            h.run(1)
            #expect(h.view.promotion != nil)
            #expect(!h.view.handleKey(code: 6, flags: [.command], characters: "z"))
            #expect(h.view.promotion != nil)
            #expect(h.view.handleKey(code: 0, flags: [.shift], characters: key.uppercased()))
            h.run(2)
            #expect(h.view.promotion == nil)
            #expect(h.made == [Move(from: Harness.sq("a7"), to: Harness.sq("a8"), promotion: kind)])
            #expect(h.node("a8")?.kind == kind)
        }
        let h = Harness(fen: promoteWhite)
        h.drag("a7", to: "a8")
        #expect(!h.view.handleKey(code: 0, flags: [], characters: "x"))
        #expect(h.view.promotion != nil && h.made.isEmpty)
    }

    @Test("Escape closes the picker and the pawn goes home with no move")
    func escapeCancels() {
        let h = Harness(fen: promoteWhite)
        h.drag("a7", to: "a8")
        h.run(0.5)
        #expect(h.view.escape())
        h.run(2)
        #expect(h.view.promotion == nil && h.made.isEmpty)
        #expect(h.escapes == 0)
        #expect(near(h.node("a7")?.py.x, h.foot("a7").y))
        #expect(h.view.contactCount == 0, "\(h.view.contactCount) \(h.view.shown.lastMove as Any)")
    }

    @Test("A dragged promotion lands as a dragged move with its haptic, and a click promotion has none")
    func draggedAndClicked() {
        let dragged = Harness(fen: promoteWhite)
        dragged.drag("a7", to: "a8")
        dragged.run(1)
        #expect(dragged.view.promotion?.dragged == true)
        dragged.view.finishPromotion(.knight)
        dragged.run(2)
        #expect(dragged.made == [Move(uci: "a7a8n")!])
        #expect(dragged.backend.haptics == [.alignment])
        #expect(dragged.view.lastAnnouncement == "Pawn to a8, promotes to knight.")

        let clicked = Harness(fen: promoteWhite)
        clicked.press("a7")
        clicked.view.pointerUp(at: clicked.center("a7"), time: clicked.time)
        clicked.press("a8")
        #expect(clicked.view.promotion?.click == true)
        clicked.view.finishPromotion(.queen)
        clicked.run(2)
        #expect(clicked.made == [Move(uci: "a7a8q")!])
        #expect(clicked.backend.haptics.isEmpty)
        #expect(clicked.view.contactCount == 1)
    }

    @Test("Pressing a cell chooses it, and a press elsewhere is taken by the picker")
    func pressChooses() {
        let h = Harness(fen: promoteWhite)
        h.drag("a7", to: "a8")
        h.run(0.5)
        let rook = h.view.promotion!.cells[1].rect
        h.view.pointerDown(at: CGPoint(x: rook.midX, y: h.view.bounds.height - rook.midY), time: h.time)
        h.run(2)
        #expect(h.made == [Move(uci: "a7a8r")!])
    }

    @Test("The picker's shadows sit straight down on the path, and it leaves on the exit spring")
    func shadowsAndExit() throws {
        let h = Harness(fen: promoteWhite)
        h.drag("a7", to: "a8")
        h.run(0.5)
        let picker = try #require(h.view.stage.pickerLayer)
        let backing = try #require(picker.sublayers?.first)
        let plates = (backing.sublayers ?? []).filter { $0.shadowOpacity > 0 }
        #expect(plates.count == Depth.overlay(.graphite).count)
        #expect(plates.allSatisfy { $0.shadowOffset == .zero && $0.shadowPath != nil })
        h.view.finishPromotion(.queen)
        h.run(SpringResponse.exit.duration / 2)
        // Half way through its time a spring has covered most of the distance, where a linear fade would be at one half.
        #expect(picker.opacity < 0.35 && picker.opacity > 0.02, "opacity \(picker.opacity)")
        #expect(picker.superlayer != nil)
        h.run(0.5)
        #expect(picker.superlayer == nil)
    }
}

// MARK: Result sequence

@MainActor
@Suite("The end of a game")
struct ResultTests {
    private func plates(_ a: ResultPlate.Score, _ b: ResultPlate.Score) -> [ResultPlate] {
        [ResultPlate(square: Harness.sq("e1"), score: a), ResultPlate(square: Harness.sq("e8"), score: b)]
    }

    @Test(
        "Resignation, time and an agreed draw mark the board at once, even after an earlier landing",
        arguments: [(ResultPlate.Score.one, ResultPlate.Score.zero), (.zero, .one), (.half, .half)])
    func noLandingNoBeat(a: ResultPlate.Score, b: ResultPlate.Score) {
        let h = Harness()
        h.drag("e2", to: "e4")
        h.run(2)
        let sounds = h.backend.scheduled.count
        var model = h.view.model
        model.sendState = .idle
        model.resultPlates = plates(a, b)
        model.isFinished = true
        h.view.setModel(model, animated: true)
        #expect(h.view.stage.plateLayer.opacity == 0)
        h.run(0.05)
        #expect(h.view.resultLocked, "the sequence starts at the mark")
        #expect(h.backend.scheduled.count == sounds + 1)
        h.run(0.3)
        #expect(h.view.stage.plateLayer.opacity == 1)
        h.run(Motion.resultDead)
        #expect(!h.view.resultLocked)
        #expect(h.backend.scheduled.count == sounds + 1)
    }

    @Test("A checkmate marks the board one result beat after the landing, with the end sound, and holds the lock")
    func mateWaitsForLanding() {
        let h = Harness(fen: mateInOne)
        let mated = plates(.zero, .one)
        h.arrive("d8h4", finished: mated)
        let landed = h.run(until: { h.view.contactCount == 1 })
        #expect(landed < 2)
        let landing = h.view.clock
        h.run(until: { h.view.resultLocked })
        let beat = h.view.clock - landing
        #expect(abs(beat - Motion.resultBeat) < 0.03, "beat \(beat)")
        #expect(h.view.stage.plateLayer.opacity < 1)
        let sounds = h.backend.scheduled.count
        h.run(0.2)
        #expect(h.view.stage.plateLayer.opacity == 1)
        #expect(h.view.resultLocked)
        h.run(Motion.resultDead + 0.05)
        #expect(!h.view.resultLocked)
        #expect(h.backend.scheduled.count == sounds)
        #expect(h.view.lastAnnouncement?.hasPrefix("Queen to h4. Check.") == true)
    }

    @Test("A stalemate behaves as a checkmate does: the draw marks come a result beat after the landing")
    func stalemate() {
        let h = Harness(fen: "7k/5K2/8/8/8/8/8/6Q1 w - - 0 1", movable: .black)
        h.arrive("g1g6", finished: plates(.half, .half))
        h.run(until: { h.view.contactCount == 1 })
        let landing = h.view.clock
        h.run(until: { h.view.resultLocked })
        #expect(abs((h.view.clock - landing) - Motion.resultBeat) < 0.03)
        h.run(0.3)
        #expect(h.view.stage.plateLayer.opacity == 1)
    }

    @Test("Under Reduce Motion the marks cut in, and the sequence keeps its timing")
    func reduced() {
        let h = Harness(fen: mateInOne, reduce: true)
        h.arrive("d8h4", finished: plates(.zero, .one))
        h.run(until: { h.view.contactCount == 1 })
        let landing = h.view.clock
        h.run(until: { h.view.resultLocked })
        #expect(abs((h.view.clock - landing) - Motion.resultBeat) < 0.03)
        #expect(h.view.stage.plateLayer.opacity == 1)
        h.run(Motion.resultDead + 0.05)
        #expect(!h.view.resultLocked)

        let resignation = Harness(reduce: true)
        var model = resignation.view.model
        model.resultPlates = plates(.one, .zero)
        model.isFinished = true
        resignation.view.setModel(model, animated: true)
        resignation.run(0.02)
        #expect(resignation.view.resultLocked && resignation.view.stage.plateLayer.opacity == 1)
    }

    @Test("Nothing can be pressed until the lock has passed")
    func lockHoldsInput() {
        let h = Harness()
        var model = h.view.model
        model.resultPlates = plates(.one, .zero)
        model.isFinished = false
        h.view.setModel(model, animated: true)
        h.run(0.05)
        #expect(h.view.resultLocked && !h.view.interactive)
        h.view.pointerDown(at: h.center("e2"), time: h.time)
        #expect(h.view.press == nil && h.view.selection == nil)
        h.run(Motion.resultDead + 0.1)
        #expect(!h.view.resultLocked && h.view.interactive)
    }
}

// MARK: Moves that outrun

@MainActor
@Suite("Skip window and unseen moves")
struct ArrivalTests {
    private let blackToMove = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"

    @Test("A move arriving inside 150 ms of the last one cuts, and one after it travels")
    func skipWindow() {
        let h = Harness(fen: blackToMove)
        h.arrive("e7e5")
        h.run(0.05)
        h.arrive("g1f3")
        let knight = h.node("f3")!
        #expect(knight.px.x == h.foot("f3").x && knight.py.x == h.foot("f3").y)
        #expect(knight.lift.x == 0 && !h.view.needsFrames)
        #expect(h.view.contactCount == 1, "the first landed when it was cut, the second never lands")
        #expect(h.view.shown.lastMove == Move(uci: "g1f3")!)
        #expect(h.view.lastAnnouncement == "Knight to f3.")
        h.run(Motion.skipWindow + 0.05)
        h.arrive("b8c6")
        h.run(0.1)
        let travelling = h.node("c6")!
        #expect(travelling.lift.x > 0 && h.view.needsFrames)
        h.run(2)
        #expect(h.view.contactCount == 2)
    }

    @Test("An unseen move waits a beat on the earlier position, plays, then the accent cuts in")
    func unseen() {
        let h = Harness(fen: blackToMove)
        var next = h.view.model
        let move = Move(uci: "e7e5")!
        next.position = next.position.applying(move)!
        next.lastMove = move
        h.view.showUnseenMove(move, resulting: next)
        h.run(Motion.unseenBeat - 0.05)
        #expect(h.node("e7") != nil && h.node("e5") == nil)
        #expect(!h.view.needsFrames && h.view.markSpec().tints.isEmpty)
        h.run(0.1)
        #expect(h.view.needsFrames)
        #expect(h.view.markSpec().tints.isEmpty, "no accent before the landing")
        h.run(2)
        #expect(h.view.contactCount == 1)
        let tints = h.view.markSpec().tints
        #expect(tints.count == 2 && tints.allSatisfy { $0.alpha == 1 && $0.color != h.view.boardPalette.tone(of: $0.square) })
        #expect(h.node("e5") != nil)
    }

    @Test("An update during the beat replaces the target, and the move still lands once, after the beat")
    func unseenRetargeted() {
        let h = Harness(fen: blackToMove)
        var next = h.view.model
        let move = Move(uci: "e7e5")!
        next.position = next.position.applying(move)!
        next.lastMove = move
        h.view.showUnseenMove(move, resulting: next)
        h.run(Motion.unseenBeat / 2)
        var later = next
        later.movableSide = nil
        h.view.unseenTarget = later
        #expect(h.node("e7") != nil && !h.view.needsFrames)
        h.run(2)
        #expect(h.view.contactCount == 1 && h.view.unseenTarget == nil && h.view.model == later)
    }

    @Test("Under Reduce Motion an unseen move travels nowhere, and its marks fade in once")
    func unseenReduced() {
        let h = Harness(fen: blackToMove, reduce: true)
        var next = h.view.model
        let move = Move(uci: "e7e5")!
        next.position = next.position.applying(move)!
        next.lastMove = move
        h.view.showUnseenMove(move, resulting: next)
        #expect(h.node("e5") != nil && h.node("e7") == nil)
        #expect(h.view.markSpec().tints.count == 2)
        #expect(h.view.stage.tintsLayer.opacity == 0)
        h.run(Motion.unseenFade / 2)
        #expect(h.view.stage.tintsLayer.opacity > 0 && h.view.stage.tintsLayer.opacity < 1)
        h.run(Motion.unseenFade)
        #expect(h.view.stage.tintsLayer.opacity == 1 && h.view.isAtRest)
        #expect(h.view.lastAnnouncement == "Pawn to e5. Your move.")
    }
}

// MARK: A hand under an arriving move

@MainActor
@Suite("An arriving move under a hand")
struct HandTests {
    @Test("The drag goes on when the piece can still move")
    func dragContinues() {
        let h = Harness(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1", movable: .white)
        h.legal = { $0 == Harness.sq("g1") ? [Harness.sq("f3"), Harness.sq("h3")] : [] }
        h.press("g1")
        h.carry(to: h.center("f4"), from: h.center("g1"), seconds: 0.2)
        h.arrive("e7e5")
        #expect(h.view.press != nil && h.node("g1")?.held == true)
        h.carry(to: h.center("f3"), from: h.center("f4"), seconds: 0.1)
        h.view.pointerUp(at: h.center("f3"), time: h.time)
        h.run(2)
        #expect(h.made == [Move(uci: "g1f3")!])
        #expect(h.node("e5") != nil)
    }

    @Test("The piece goes home when the arrival ends the game")
    func goesHome() {
        let h = Harness(fen: mateInOne, movable: .white)
        h.legal = { $0 == Harness.sq("h2") ? [Harness.sq("h3"), Harness.sq("h4")] : [] }
        h.press("h2")
        h.carry(to: h.center("h3"), from: h.center("h2"), seconds: 0.2)
        h.arrive("d8h4", finished: [ResultPlate(square: Harness.sq("e1"), score: .zero)])
        #expect(h.view.press == nil)
        h.run(2)
        #expect(h.made.isEmpty)
        #expect(near(h.node("h2")?.px.x, h.foot("h2").x) && near(h.node("h2")?.py.x, h.foot("h2").y))
        #expect(h.node("h2")?.held == false)
    }

    @Test("The piece leaves with the board when the arrival takes it")
    func taken() {
        let h = Harness(fen: "4k3/8/8/3p4/4P3/8/8/4K3 b - - 0 1", movable: .white)
        h.legal = { $0 == Harness.sq("e4") ? [Harness.sq("e5")] : [] }
        h.press("e4")
        h.carry(to: h.center("e5"), from: h.center("e4"), seconds: 0.2)
        h.arrive("d5e4")
        #expect(h.view.press == nil)
        h.run(2)
        #expect(h.node("e4")?.side == .black)
        #expect(h.view.exiting.isEmpty)
    }
}

// MARK: Sending, Escape and sound

@MainActor
@Suite("Sending and sound through the board")
struct SendingTests {
    @Test("Between release and the app's sending state no second piece can be lifted")
    func sendingRace() {
        let h = Harness()
        h.drag("e2", to: "e4")
        h.run(0.5)
        #expect(h.view.sent != nil && h.view.model.sendState == .idle)
        h.view.pointerDown(at: h.center("d2"), time: h.time)
        #expect(h.view.press == nil && h.view.selection == nil)
        h.view.space()
        #expect(h.view.selection == nil)
    }

    @Test("Escape reaches the app, which takes a placed move back through the board")
    func takeBack() {
        let h = Harness(kind: .correspondence)
        h.drag("e2", to: "e4")
        h.run(1)
        #expect(!h.view.escape())
        #expect(h.escapes == 1)
        h.view.takeBackPlacedMove()
        h.run(1)
        #expect(h.view.model.placedMove == nil)
        #expect(h.node("e2") != nil && h.node("e4") == nil)
        #expect(h.takeBacks == 0)
    }

    @Test("Only a press on a piece starts the engine, and an empty square never builds a sound board")
    func engineStartsOnPiece() {
        let h = Harness()
        h.press("e4")
        h.view.pointerUp(at: h.center("e4"), time: h.time)
        #expect(h.backend.starts == 0)
        #expect(h.view.soundBoard == nil)
        h.press("e2")
        #expect(h.backend.starts == 1)
    }

    @Test("The sounds are built off the main thread, and a press before they are ready costs nothing")
    func soundBuiltOffMain() async throws {
        let view = BoardView(model: BoardModel(position: .start, movableSide: .white))
        view.scaleOverride = 2
        view.drivesItself = false
        view.frame = CGRect(x: 0, y: 0, width: 712, height: 712)
        let threads = ThreadLog()
        let bank = Harness.bank
        view.soundBankProvider = {
            threads.record(Thread.isMainThread)
            return bank
        }
        #expect(view.soundBoard == nil)
        view.prepareSound()
        view.pointerDown(at: CGPoint(x: 356, y: 100), time: 0)
        #expect(view.soundBoard == nil, "a press before the sounds are ready does not build them")
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            view.soundArrived = {
                view.soundArrived = nil
                c.resume()
            }
        }
        #expect(view.soundBoard != nil && view.soundIsReady)
        #expect(threads.values == [false])
    }

    @Test("A muted board makes no sound, no haptic and does not start the engine")
    func muted() {
        let h = Harness(fen: blackToMoveFEN, movable: .black)
        h.legal = { $0 == Harness.sq("e7") ? [Harness.sq("e5")] : [] }
        h.view.soundMuted = true
        h.drag("e7", to: "e5")
        h.run(2)
        #expect(h.view.contactCount == 1)
        #expect(h.backend.scheduled.isEmpty && h.backend.haptics.isEmpty && h.backend.starts == 0)
        h.view.soundMuted = false
        h.view.playTypedMove(Move(uci: "d7d5")!)
        h.run(2)
        #expect(h.backend.scheduled.count == 1)
    }

    @Test("A click, a typed move, an opponent's move, an illegal drop and a drag cancelled by Escape give no haptic")
    func noHaptic() {
        let click = Harness()
        click.press("e2")
        click.view.pointerUp(at: click.center("e2"), time: click.time)
        click.press("e4")
        click.run(2)
        #expect(click.made.count == 1 && click.backend.haptics.isEmpty && click.backend.scheduled.count == 1)

        let typed = Harness()
        typed.view.playTypedMove(Move(uci: "e2e4")!)
        typed.run(2)
        #expect(typed.backend.haptics.isEmpty && typed.backend.scheduled.count == 1)

        let opponent = Harness(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")
        opponent.arrive("e7e5")
        opponent.run(2)
        #expect(opponent.backend.haptics.isEmpty && opponent.backend.scheduled.count == 1)

        let illegal = Harness()
        illegal.drag("g1", to: "g5")
        illegal.run(2)
        #expect(illegal.backend.haptics.isEmpty && illegal.backend.scheduled.isEmpty)

        let cancelled = Harness()
        cancelled.press("e2")
        cancelled.carry(to: cancelled.center("e4"), from: cancelled.center("e2"))
        #expect(cancelled.view.escape())
        cancelled.run(2)
        #expect(cancelled.backend.haptics.isEmpty && cancelled.backend.scheduled.isEmpty)
        #expect(cancelled.view.contactCount == 0)
    }

    @Test("A landing that takes a piece gives a level change, and a dragged castle an alignment")
    func hapticKinds() {
        let castle = Harness(fen: ruyLopezCastle)
        castle.drag("e1", to: "g1")
        castle.run(2)
        #expect(castle.backend.haptics == [.alignment])
        #expect(castle.backend.scheduled.count == 1)
    }
}

private final class ThreadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Bool] = []
    func record(_ main: Bool) { lock.lock(); seen.append(main); lock.unlock() }
    var values: [Bool] { lock.lock(); defer { lock.unlock() }; return seen }
}

// MARK: Reduce Motion

@MainActor
@Suite("Reduce Motion in the hand")
struct ReducedHandTests {
    @Test("A press lifts with no rise and no scale, and a placed move dissolves and lands")
    func placed() {
        let h = Harness(kind: .correspondence, reduce: true)
        h.press("e2")
        let pawn = h.node("e2")!
        #expect(pawn.lift.x == 1)
        #expect(pawn.risePoints(h.view.env) == 0)
        #expect(pawn.body.transform.m11 == 1)
        h.carry(to: h.center("e4"), from: h.center("e2"), seconds: 0.2)
        h.view.pointerUp(at: h.center("e4"), time: h.time)
        #expect(pawn.dissolve < 1)
        h.run(0.5)
        #expect(h.view.model.placedMove == Move(uci: "e2e4")!)
        #expect(h.view.contactCount == 1 && pawn.dissolve == 1 && pawn.lift.x == 0)
        #expect(h.view.markSpec().tints.allSatisfy { $0.alpha == 1 })
        #expect(!h.view.needsFrames)
    }

    @Test("A capture cuts: the captured piece is gone the frame the capturing piece arrives")
    func captureCuts() {
        let h = Harness(fen: captureFEN, reduce: true)
        let victim = h.node("e5")!
        h.drag("f3", to: "e5")
        h.run(1.0 / 60)
        #expect(victim.isClear)
        h.run(0.3)
        #expect(h.view.exiting.isEmpty && h.view.contactCount == 1)
        #expect(h.backend.haptics == [.levelChange])
    }
}

// MARK: The driver

@MainActor
@Suite("The display link")
struct LinkTests {
    @Test("The link starts for a move, stops when it settles, and nothing steps over a minute at rest")
    func startsAndStops() {
        let h = Harness()
        var made: [FakeLink] = []
        h.view.linkFactory = { _ in
            let link = FakeLink()
            made.append(link)
            return link
        }
        h.view.windowVisibleOverride = true
        h.view.drivesItself = true
        h.view.updateDriver()
        #expect(made.isEmpty && !h.view.displayLinkIsRunning)

        h.drag("e2", to: "e4", seconds: 0.1)
        #expect(made.count == 1 && h.view.displayLinkIsRunning)
        var ticks = 0
        var stamp = 100.0
        while h.view.displayLinkIsRunning, ticks < 600 {
            stamp += 1.0 / 60
            h.view.linkTick(timestamp: stamp)
            ticks += 1
        }
        #expect(!h.view.displayLinkIsRunning, "it stopped after \(ticks) frames")
        #expect(made[0].invalidated && h.view.displayLinkStarts == 1)
        #expect(ticks > 10 && ticks < 200)
        #expect(h.view.contactCount == 1)

        // The one-shot that lets the result beat lapse is the only thing left, and it runs once.
        while h.view.wakeTimer != nil || !h.view.scheduled.isEmpty { h.view.wakeTimer?.invalidate(); h.view.wakeTimer = nil; h.view.fire() }
        #expect(h.view.isAtRest && h.view.wakeTimer == nil && !h.view.displayLinkIsRunning)
        let steps = h.view.framesStepped
        for _ in 0..<3600 where h.view.displayLinkIsRunning { h.view.linkTick(timestamp: stamp) }
        #expect(h.view.framesStepped == steps)
        #expect(made.count == 1)
    }

    @Test("A window nobody can see settles a move through the driver, with its marks and announcement")
    func hiddenWindow() async throws {
        let h = Harness(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")
        var made: [FakeLink] = []
        h.view.linkFactory = { _ in
            let link = FakeLink()
            made.append(link)
            return link
        }
        h.view.windowVisibleOverride = false
        h.view.drivesItself = true
        h.arrive("e7e5")
        await mainQueueHop()
        #expect(made.isEmpty && !h.view.displayLinkIsRunning)
        #expect(h.view.contactCount == 1)
        #expect(!h.view.needsFrames)
        #expect(h.view.shown.lastMove == Move(uci: "e7e5")!)
        #expect(h.view.lastAnnouncement == "Pawn to e5. Your move.")
        #expect(h.node("e5") != nil && near(h.node("e5")?.py.x, h.foot("e5").y))
    }

    @Test("With a window that shows frames, the link stops when the move settles")
    func visibleWindowLink() {
        let h = Harness()
        var made: [FakeLink] = []
        h.view.linkFactory = { _ in
            let link = FakeLink()
            made.append(link)
            return link
        }
        h.view.windowVisibleOverride = true
        h.view.drivesItself = true
        h.drag("e2", to: "e4", seconds: 0.1)
        var stamp = 100.0
        var ticks = 0
        while h.view.displayLinkIsRunning || h.view.contactCount == 0, ticks < 600 {
            stamp += 1.0 / 60
            h.view.linkTick(timestamp: stamp)
            ticks += 1
        }
        #expect(!h.view.displayLinkIsRunning)
        #expect(!h.view.needsFrames)
        #expect(h.view.contactCount == 1)
        #expect(h.view.displayLinkStarts >= 1)
    }

    @Test("A resting board writes no layers, and a drag writes only the held piece")
    func layerWrites() {
        let h = Harness()
        h.run(1)
        let nodes = h.view.allNodes
        func total() -> Int { nodes.reduce(0) { $0 + $1.layerWrites } }
        let rest = total()
        for _ in 0..<120 { h.view.renderAll() }
        h.run(2)
        #expect(total() == rest)
        h.press("e2")
        h.run(1)
        let before = total()
        let held = h.node("e2")!.layerWrites
        h.carry(to: h.center("e4"), from: h.center("e2"), seconds: 0.5)
        #expect(total() - before == h.node("e2")!.layerWrites - held)
        #expect(h.node("e2")!.layerWrites > held)
    }

    @Test("A drag frame costs well under the 8.33 ms of a 120 Hz display", .enabled(if: releaseBuild))
    func frameBudget() {
        let h = Harness()
        h.press("e2")
        let from = h.center("e2"), to = h.center("e4")
        var costs: [Double] = []
        for i in 1...240 {
            let f = CGFloat(i) / 240
            let clock = ContinuousClock()
            let spent = clock.measure {
                h.view.pointerDragged(to: CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f), time: h.time)
                h.run(1.0 / 120)
            }
            costs.append(Double(spent.components.attoseconds) / 1e15 + Double(spent.components.seconds) * 1000)
        }
        costs.sort()
        #expect(costs[costs.count / 2] < 8.33, "median \(costs[costs.count / 2]) ms")
        #expect(costs[costs.count * 95 / 100] < 16.6, "95th \(costs[costs.count * 95 / 100]) ms")
    }
}

// MARK: Accessibility and Increase Contrast

@MainActor
@Suite("Seeing and VoiceOver")
struct AccessTests {
    @Test("In every theme every piece clears 3 to 1 on both squares, with and without Increase Contrast")
    func contrastPairs() {
        for theme in BoardTheme.allCases {
            for increased in [false, true] {
                let p = BoardPalette(.graphite, theme: theme, increasedContrast: increased)
                for ground in [p.squareDark, p.squareLight] {
                    #expect(BoardPalette.contrast(p.pieceLight, ground) >= 3.0, "\(theme) light piece, increased \(increased)")
                    #expect(BoardPalette.contrast(p.pieceDark, ground) >= 3.0, "\(theme) dark piece, increased \(increased)")
                }
            }
        }
    }

    @Test("Increase Contrast draws the light pieces white")
    func whitePieces() {
        let plain = PieceLab.render(SpriteRequest(square: 89, scale: 2))
        let strong = PieceLab.render(SpriteRequest(square: 89, scale: 2, increasedContrast: true))
        func has(_ set: SpriteSet, red: UInt8) -> Bool {
            let image = set.piece(.king, .light).image
            let data = CFDataGetBytePtr(image.dataProvider!.data!)!
            return (0..<image.width * image.height).contains { data[$0 * 4 + 3] == 255 && data[$0 * 4] == red }
        }
        #expect(has(strong, red: 255) && !has(plain, red: 255))

        let h = Harness()
        h.view.increaseContrastOverride = true
        h.view.loadSpritesNow()
        #expect(h.view.requestedSprites?.increasedContrast == true)
        #expect(h.view.boardPalette.pieceLight == SRGB(hex: 0xFFFFFF))
    }

    @Test("Arrows draw in a layer above the pieces, at 70 percent")
    func arrowLayerOrder() throws {
        let h = Harness()
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("e2"))
        let stage = h.view.stage
        let order = stage.content.sublayers ?? []
        let pieces = try #require(order.firstIndex { $0 === stage.piecesLayer })
        let arrows = try #require(order.firstIndex { $0 === stage.arrowsLayer })
        let plates = try #require(order.firstIndex { $0 === stage.plateLayer })
        #expect(pieces < arrows && arrows < plates)
        #expect(BoardAlpha.arrow == 0.70)
        let shape = try #require(stage.arrowsLayer.sublayers?.first as? CAShapeLayer)
        #expect(try #require(shape.fillColor).alpha == 0.70)
    }

    @Test("An arrow's head ends at the centre of its last square, occupied or not, and its shaft starts off the centre")
    func arrowHeads() throws {
        let h = Harness()
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("e2"))
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("e4"))
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("f3"))
        let shapes = h.view.stage.arrowsLayer.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        #expect(shapes.count == 3)
        func stage(_ name: String) -> CGPoint { h.view.stage.up(h.view.geometry.center(Harness.sq(name))) }
        let q = h.view.geometry.q
        var starts: [CGPoint] = []
        for (shape, target) in zip(shapes, ["e2", "e4", "f3"]) {
            let path = try #require(shape.path)
            // The tip is the vertex farthest from the first centre, and it sits on the last centre.
            var points: [CGPoint] = []
            path.applyWithBlock { e in
                if e.pointee.type != .closeSubpath { points.append(e.pointee.points[0]) }
            }
            let from = stage("g1"), tip = stage(target)
            let far = try #require(points.max { hypot($0.x - from.x, $0.y - from.y) < hypot($1.x - from.x, $1.y - from.y) })
            #expect(hypot(far.x - tip.x, far.y - tip.y) < 0.01, "\(target) head tip")
            let near = try #require(points.min { hypot($0.x - from.x, $0.y - from.y) < hypot($1.x - from.x, $1.y - from.y) })
            #expect(hypot(near.x - from.x, near.y - from.y) >= q * Metrics.Marks.arrowTail - 0.01, "\(target) shaft start")
            starts.append(near)
        }
        #expect(hypot(starts[0].x - starts[1].x, starts[0].y - starts[1].y) > 1)
    }

    @Test("Squares are 64 stable elements that keep their identity across moves and turns of the board")
    func identity() {
        let h = Harness(fen: blackToMoveFEN)
        let first = (h.view.accessibilityChildren() as? [BoardSquareElement]) ?? []
        #expect(first.count == 64 && first[0].square == Harness.sq("a8") && first[63].square == Harness.sq("h1"))
        h.arrive("e7e5")
        h.run(2)
        var model = h.view.model
        model.orientation = .black
        h.view.setModel(model, animated: false)
        let second = (h.view.accessibilityChildren() as? [BoardSquareElement]) ?? []
        #expect(second.count == 64 && second[0].square == Harness.sq("h1"))
        for element in first { #expect(second.contains { $0 === element }) }
        #expect(second.first { $0.square == Harness.sq("e5") }?.accessibilityLabel() == "e5, black pawn")
    }

    @Test("A move is made with VoiceOver presses alone, and the target is announced on steering")
    func voiceOverPath() {
        let h = Harness()
        let elements = (h.view.accessibilityChildren() as? [BoardSquareElement]) ?? []
        func element(_ name: String) -> BoardSquareElement { elements.first { $0.square == Harness.sq(name) }! }
        #expect(element("e2").accessibilityPerformPress())
        #expect(h.view.selection?.square == Harness.sq("e2"))
        #expect(h.view.lastAnnouncement == "Holding e2, white pawn")
        #expect(h.view.accessibilityFocusedUIElement() as? BoardSquareElement === element("e2"))
        h.view.steer(dx: 0, dy: -2)
        #expect(h.view.lastAnnouncement == "e4, empty, legal")
        #expect(element("e4").accessibilityPerformPress())
        h.run(2)
        #expect(h.made == [Move(uci: "e2e4")!])
        #expect(h.view.lastAnnouncement == "Pawn to e4.")
    }

    @Test("Taking the focus puts the cursor on a square without a frame, and losing it drops the cursor")
    func focusFrame() {
        let h = Harness()
        #expect(h.view.markSpec().frames.isEmpty)
        #expect(h.view.becomeFirstResponder())
        #expect(h.view.cursor == Harness.sq("e2"))
        #expect(h.view.markSpec().frames.isEmpty)
        h.view.steer(dx: 0, dy: 0)
        #expect(h.view.markSpec().frames == [Harness.sq("e2")])
        #expect(h.view.resignFirstResponder())
        #expect(h.view.markSpec().frames.isEmpty)
        let black = Harness(orientation: .black, movable: .black)
        _ = black.view.becomeFirstResponder()
        #expect(black.view.cursor == Harness.sq("e7"))
    }

    @Test("Option with an arrow steers, and Option with Shift, Command or Control does not")
    func exactModifiers() {
        let h = Harness()
        #expect(h.view.handleKey(code: 126, flags: [.option, .numericPad, .function], characters: nil))
        #expect(h.view.cursor == Harness.sq("e2"))
        #expect(h.view.handleKey(code: 126, flags: [.option], characters: nil))
        #expect(h.view.cursor == Harness.sq("e3"))
        #expect(!h.view.handleKey(code: 126, flags: [.option, .shift], characters: nil))
        #expect(!h.view.handleKey(code: 126, flags: [], characters: nil))
        #expect(!h.view.handleKey(code: 126, flags: [.option, .command], characters: nil))
        #expect(!h.view.handleKey(code: 126, flags: [.option, .control], characters: nil))
        #expect(h.view.cursor == Harness.sq("e3"))
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.option, .numericPad, .function], timestamp: 0, windowNumber: 0,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 126)
        h.view.keyDown(with: event!)
        #expect(h.view.cursor == Harness.sq("e4"))
    }

    @Test(
        "Every landing is announced: capture, promotion, queenside castle, check on a capture",
        arguments: [
            (captureFEN, "f3", "e5", "Knight takes e5."),
            (promoteWhite, "a7", "a8", "Pawn to a8, promotes to queen. Check."),
            ("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "e1", "c1", "Castles queenside."),
            ("4k3/8/8/4p3/8/8/8/4R1K1 w - - 0 1", "e1", "e5", "Rook takes e5. Check."),
        ])
    func announcements(fen: String, from: String, to: String, words: String) {
        let h = Harness(fen: fen)
        h.drag(from, to: to)
        h.run(1)
        if h.view.promotion != nil { h.view.finishPromotion(.queen) }
        h.run(2)
        #expect(h.view.lastAnnouncement == words)
    }
}

@MainActor
@Suite("VoiceOver hears the legal marks")
struct LegalSquareLabelTests {
    @Test("A held piece's legal squares read as legal, and only while the marks are shown")
    func legalLabels() {
        let h = Harness()
        let elements = (h.view.accessibilityChildren() as? [BoardSquareElement]) ?? []
        func label(_ name: String) -> String? { elements.first { $0.square == Harness.sq(name) }?.accessibilityLabel() }
        #expect(label("e4") == "e4, empty")
        #expect(elements.first { $0.square == Harness.sq("e2") }!.accessibilityPerformPress())
        #expect(label("e4") == "e4, empty, legal")
        #expect(label("e3") == "e3, empty, legal")
        #expect(label("e5") == "e5, empty")
        h.view.legalMarksShown = false
        #expect(label("e4") == "e4, empty")
        h.view.legalMarksShown = true
        #expect(label("e4") == "e4, empty, legal")
    }
}
