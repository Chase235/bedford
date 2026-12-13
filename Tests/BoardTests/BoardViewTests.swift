import AppKit
@testable import Board
import Design
import Rules
import Testing

@MainActor
@Suite("Board view")
struct BoardViewTests {
    // MARK: Hit testing and layout

    @Test("Points map to squares in both orientations, and square frames agree")
    func hitTesting() {
        let white = BoardGeometry(q: 89, orientation: .white)
        let black = BoardGeometry(q: 89, orientation: .black)
        #expect(white.square(at: CGPoint(x: 10, y: 10)) == Harness.sq("a8"))
        #expect(white.square(at: CGPoint(x: 700, y: 700)) == Harness.sq("h1"))
        #expect(black.square(at: CGPoint(x: 10, y: 10)) == Harness.sq("h1"))
        #expect(black.square(at: CGPoint(x: 700, y: 700)) == Harness.sq("a8"))
        #expect(white.square(at: CGPoint(x: 712, y: 5)) == nil)
        #expect(white.square(at: CGPoint(x: -1, y: 5)) == nil)
        for orientation in Side.allCases {
            let g = BoardGeometry(q: 44, orientation: orientation)
            for square in Square.all { #expect(g.square(at: CGPoint(x: g.rect(square).midX, y: g.rect(square).midY)) == square) }
        }
        let h = Harness(orientation: .black)
        for square in Square.all {
            let r = h.view.squareFrame(square)
            #expect(h.view.square(at: CGPoint(x: r.midX, y: r.midY)) == square)
        }
        #expect(h.view.filesLeftToRight == [7, 6, 5, 4, 3, 2, 1, 0])
        #expect(h.view.ranksTopToBottom == [0, 1, 2, 3, 4, 5, 6, 7])
    }

    // MARK: Springs

    @Test("The snap spring settles without overshoot, even from a release velocity")
    func snapSettles() {
        for v0 in [0.0, 3.0, 6.0] {
            var s = SpringState(0, spec: .snap)
            s.target = 1
            s.v = v0
            var peak = 0.0
            for _ in 0..<(480 * 2) { s.step(1.0 / 480); peak = max(peak, s.x) }
            #expect(peak <= 1.0 + 1e-6, "v0 \(v0) peaked at \(peak)")
            #expect(s.isSettled(0.001, 0.01))
        }
    }

    @Test("The thrown spring overshoots by about one and a half percent")
    func thrownOvershoots() {
        var s = SpringState(0, spec: .snapThrown)
        s.target = 1
        var peak = 0.0
        for _ in 0..<(480 * 2) { s.step(1.0 / 480); peak = max(peak, s.x) }
        #expect(peak > 1.012 && peak < 1.018, "peak \(peak)")
        #expect(s.isSettled(0.001, 0.01))
    }

    // MARK: Landings

    @Test("Contact fires once per landing, with sound and a haptic, and never for an illegal drop")
    func contactOnce() {
        let h = Harness()
        h.drag("e2", to: "e4")
        h.run(1)
        #expect(h.view.contactCount == 1)
        #expect(h.backend.scheduled.count == 1)
        #expect(h.backend.haptics == [.alignment])
        h.run(2)
        #expect(h.view.contactCount == 1)
        #expect(h.made == [Move(uci: "e2e4")!])

        let illegal = Harness()
        illegal.drag("g1", to: "g5")
        illegal.run(2)
        #expect(illegal.view.contactCount == 0)
        #expect(illegal.backend.scheduled.isEmpty)
        #expect(illegal.backend.haptics.isEmpty)
        #expect(illegal.made.isEmpty)
        #expect(illegal.node("g1") != nil)
        #expect(near(illegal.node("g1")?.px.x, illegal.foot("g1").x))
    }

    @Test("Contact comes when the rise passes under half a point, after the snap")
    func contactTiming() {
        let h = Harness()
        h.drag("e2", to: "e4")
        var rise = -1.0
        var frames = 0
        while h.view.contactCount == 0, frames < 600 {
            h.run(1.0 / 60)
            frames += 1
        }
        rise = h.node("e4")?.risePoints(h.view.env) ?? -1
        #expect(h.view.contactCount == 1)
        #expect(rise >= 0 && rise < 0.5)
    }

    @Test("A captured piece is gone before contact, and a capture sounds as a capture")
    func captureExitsFirst() {
        let h = Harness(fen: captureFEN)
        h.press("f3")
        h.carry(to: h.center("e5"), from: h.center("f3"))
        let victim = h.node("e5")!
        h.view.pointerUp(at: h.center("e5"), time: h.time)
        var sawVictim = false
        var frames = 0
        while h.view.contactCount == 0, frames < 600 {
            if victim.body.superlayer != nil, !victim.isClear { sawVictim = true }
            h.run(1.0 / 60)
            frames += 1
        }
        #expect(sawVictim)
        #expect(victim.isClear)
        #expect(h.view.exiting.isEmpty)
        #expect(h.backend.haptics == [.levelChange])
    }

    @Test("A flick that ends short of a legal square carries in by projection, and a fast one is thrown")
    func flickCarriesIn() {
        let h = Harness()
        let a = h.center("g1"), b = h.center("f3")
        let length = hypot(b.x - a.x, b.y - a.y)
        let d = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        let release = CGPoint(x: b.x - d.x * h.q, y: b.y - d.y * h.q)
        let run = CGPoint(x: release.x - d.x * 70, y: release.y - d.y * 70)
        h.press("g1")
        h.carry(to: run, from: a, seconds: 0.35)
        h.carry(to: release, from: run, seconds: 0.1)
        h.view.pointerUp(at: release, time: h.time)
        h.run(1)
        #expect(h.made == [Move(uci: "g1f3")!])
        #expect(h.node("f3")?.px.spec == SpringSpec.snapThrown || h.node("f3")?.px.spec == SpringSpec.snap)
    }

    @Test("Castling: the king goes at once and the rook starts one beat later")
    func castleBeat() {
        let h = Harness(fen: ruyLopezCastle)
        h.press("e1")
        h.carry(to: h.center("g1"), from: h.center("e1"))
        let rook = h.node("h1")!
        let rookHome = h.foot("h1")
        h.view.pointerUp(at: h.center("g1"), time: h.time)
        let king = h.node("g1")!
        #expect(near(king.px.target, h.foot("g1").x))
        #expect(near(rook.px.target, rookHome.x))
        h.run(0.02)
        #expect(near(rook.px.target, rookHome.x))
        h.run(0.04)
        #expect(near(rook.px.target, h.foot("f1").x))
        h.run(2)
        #expect(h.node("f1") === rook)
        #expect(h.view.contactCount == 1)
        #expect(h.made == [Move(uci: "e1g1")!])
    }

    @Test("A king dropped on its own rook castles")
    func castleOntoRook() {
        let h = Harness(fen: ruyLopezCastle)
        h.drag("e1", to: "h1")
        h.run(2)
        #expect(h.made == [Move(uci: "e1g1")!])
    }

    // MARK: Reduce Motion

    @Test("Reduce Motion turns snap, arrive and home into dissolves")
    func reduceMotion() {
        let h = Harness(reduce: true)
        h.press("e2")
        let off = CGPoint(x: h.center("e4").x + 12, y: h.center("e4").y + 9)
        h.carry(to: off, from: h.center("e2"), seconds: 0.2)
        #expect(near(h.node("e2")!.px.x, off.x))
        h.view.pointerUp(at: off, time: h.time)
        let pawn = h.node("e4")!
        #expect(near(pawn.px.x, h.foot("e4").x))
        #expect(pawn.dissolve < 1)
        h.run(1.0 / 60)
        #expect(pawn.lift.x == 0)
        h.run(0.3)
        #expect(pawn.dissolve == 1)
        #expect(h.view.contactCount == 1)

        let arrive = Harness(reduce: true)
        var next = arrive.model
        next.position = arrive.model.position.applying(Move(uci: "e2e4")!)!
        arrive.view.playArrivingMove(Move(uci: "e2e4")!, resulting: next)
        let moved = arrive.node("e4")!
        #expect(near(moved.px.x, arrive.foot("e4").x))
        #expect(moved.dissolve < 1)
        arrive.run(0.3)
        #expect(moved.dissolve == 1 && arrive.view.contactCount == 1)

        let home = Harness(reduce: true)
        home.drag("g1", to: "g5")
        let knight = home.node("g1")!
        #expect(near(knight.px.x, home.foot("g1").x))
        #expect(knight.dissolve < 1)
        home.run(0.3)
        #expect(knight.dissolve == 1 && home.view.contactCount == 0)
    }

    @Test("Without Reduce Motion an arriving move lifts and travels on a spring")
    func arriveTravels() {
        let h = Harness()
        var next = h.model
        next.position = h.model.position.applying(Move(uci: "e2e4")!)!
        h.view.playArrivingMove(Move(uci: "e2e4")!, resulting: next)
        h.run(0.1)
        let pawn = h.node("e4")!
        #expect(near(pawn.px.x, h.foot("e4").x))
        #expect(pawn.py.x > h.foot("e4").y)
        #expect(pawn.lift.x > 0)
        #expect(h.view.contactCount == 0)
        h.run(2)
        #expect(h.view.contactCount == 1)
        #expect(h.backend.haptics.isEmpty)
        #expect(h.view.lastAnnouncement == "Pawn to e4.")
    }

    // MARK: Tints

    @Test("A marked square changes, and every piece keeps 3 to 1 on it")
    func tints() {
        for theme in BoardTheme.allCases {
            for increased in [false, true] {
                let p = BoardPalette(.graphite, theme: theme, increasedContrast: increased)
                let move = Move(uci: "e2e4")!
                for kind in [TintKind.sent, .placed] {
                    let tints = p.tints(for: move, kind: kind)
                    #expect(tints.map(\.square) == [move.from, move.to])
                    for tint in tints {
                        let tone = p.tone(of: tint.square)
                        #expect(tint.alpha == 1)
                        #expect(tint.color != tone, "\(theme) \(kind) leaves \(tint.square) unchanged")
                        #expect(BoardPalette.contrast(p.pieceLight, tint.color) >= 3.0, "\(theme) light piece on \(kind)")
                        #expect(BoardPalette.contrast(p.pieceDark, tint.color) >= 3.0, "\(theme) dark piece on \(kind)")
                    }
                }
                #expect(p.tints(for: nil, kind: .sent).isEmpty)
            }
        }
        #expect(Design.Appearance.graphite.colors.accent == SRGB(hex: 0xD4BC82))
    }

    @Test("A placed move tints light, and the tint turns to the accent when the model says it is sent")
    func placedThenSent() {
        let h = Harness(kind: .correspondence)
        h.drag("e2", to: "e4")
        h.run(1)
        #expect(h.view.model.placedMove == Move(uci: "e2e4")!)
        var tints = h.view.markSpec().tints
        #expect(tints == h.view.boardPalette.tints(for: Move(uci: "e2e4")!, kind: .placed))
        #expect(h.node("e4") != nil && h.node("e2") == nil)
        var next = h.model
        next.position = h.model.position.applying(Move(uci: "e2e4")!)!
        next.lastMove = Move(uci: "e2e4")!
        next.placedMove = nil
        h.view.setModel(next, animated: false)
        tints = h.view.markSpec().tints
        #expect(tints == h.view.boardPalette.tints(for: Move(uci: "e2e4")!, kind: .sent))
        #expect(h.node("e4") != nil)
        #expect(h.view.needsFrames == false)
    }

    @Test("While sending nothing can be moved, and a refused move goes home")
    func sendingAndRefused() {
        let h = Harness()
        h.drag("e2", to: "e4")
        h.run(1)
        var model = h.model
        model.sendState = .sending
        h.view.setModel(model, animated: false)
        h.view.pointerDown(at: h.center("d2"), time: h.time)
        #expect(h.view.press == nil && h.view.selection == nil)
        #expect(h.node("e4") != nil)
        model.sendState = .refused
        h.view.setModel(model, animated: true)
        h.run(2)
        #expect(h.node("e2") != nil && h.node("e4") == nil)
        #expect(near(h.node("e2")?.px.x, h.foot("e2").x))
    }

    @Test("A premove stands on its square in the placed tint")
    func premove() {
        let h = Harness(movable: .black)
        h.legal = { $0 == Harness.sq("e7") ? [Harness.sq("e6"), Harness.sq("e5")] : [] }
        h.drag("e7", to: "e5")
        h.run(1)
        #expect(h.view.model.premove == Move(uci: "e7e5")!)
        #expect(h.node("e5") != nil && h.node("e7") == nil)
        #expect(h.view.markSpec().tints.allSatisfy { $0.alpha == 1 })
        #expect(h.made == [Move(uci: "e7e5")!])
        var cleared = h.model
        cleared.premove = nil
        h.view.setModel(cleared, animated: true)
        h.run(2)
        #expect(h.node("e7") != nil && h.node("e5") == nil)
    }

    @Test("In correspondence out of turn a piece lifts and goes back, and nothing is made")
    func correspondenceLook() {
        let h = Harness(kind: .correspondence, movable: .black)
        h.press("e7")
        #expect(h.view.press != nil)
        #expect(h.node("e7")!.lift.target == 1)
        #expect(h.view.markSpec().legalEmpty.isEmpty)
        h.carry(to: h.center("e5"), from: h.center("e7"))
        h.view.pointerUp(at: h.center("e5"), time: h.time)
        h.run(2)
        #expect(h.made.isEmpty)
        #expect(near(h.node("e7")?.px.x, h.foot("e7").x))
        #expect(h.view.contactCount == 0)
    }

    @Test("Escape on a picked up placed piece keeps the move, and a second Escape is the app's")
    func escapeKeepsPlaced() {
        let h = Harness(kind: .correspondence)
        h.drag("e2", to: "e4")
        h.run(1)
        h.press("e4")
        #expect(h.view.model.placedMove == nil)
        #expect(h.view.escape())
        h.run(2)
        #expect(h.view.model.placedMove == Move(uci: "e2e4")!)
        #expect(h.node("e4") != nil && h.node("e2") == nil)
        #expect(h.escapes == 0)
        #expect(!h.view.escape())
        #expect(h.escapes == 1)
    }

    @Test("Picking up another piece takes the placed move back and tells the app")
    func pickOtherTakesBack() {
        let h = Harness(kind: .correspondence)
        h.drag("e2", to: "e4")
        h.run(1)
        h.press("d2")
        #expect(h.takeBacks == 1)
        #expect(h.view.model.placedMove == nil)
        h.run(1)
        #expect(h.node("e2") != nil)
    }

    @Test("Click, click moves a piece, and a second click on its own square lets it go")
    func clickClick() {
        let h = Harness()
        h.press("e2")
        h.view.pointerUp(at: h.center("e2"), time: h.time)
        #expect(h.view.selection?.square == Harness.sq("e2"))
        #expect(h.view.markSpec().legalEmpty.count == 2)
        h.press("e4")
        h.run(2)
        #expect(h.made == [Move(uci: "e2e4")!])
        let other = Harness()
        other.press("e2")
        other.view.pointerUp(at: other.center("e2"), time: other.time)
        other.press("e2")
        other.view.pointerUp(at: other.center("e2"), time: other.time)
        other.run(1)
        #expect(other.view.selection == nil)
    }

    @Test("Option arrows steer the frame, Space picks up and puts down, Escape lets go")
    func keyboard() {
        let h = Harness()
        h.view.steer(dx: 0, dy: 0)
        #expect(h.view.cursor == Harness.sq("e2"))
        h.view.space()
        #expect(h.view.selection?.square == Harness.sq("e2"))
        h.view.steer(dx: 0, dy: -2)
        #expect(h.view.cursor == Harness.sq("e4"))
        #expect(h.view.markSpec().frames == [Harness.sq("e4")])
        h.view.space()
        h.run(2)
        #expect(h.made == [Move(uci: "e2e4")!])
        #expect(h.view.contactCount == 1)
        #expect(h.backend.haptics.isEmpty)

        let lets = Harness()
        lets.view.steer(dx: 0, dy: 0)
        lets.view.space()
        #expect(lets.view.escape())
        #expect(lets.view.selection == nil)
        #expect(lets.view.cursor == nil)
        #expect(!lets.view.escape() && lets.escapes == 1)
    }

    @Test("A typed move cuts to its square lifted and lowers, then makes contact")
    func typedMove() {
        let h = Harness()
        h.view.playTypedMove(Move(uci: "e2e4")!)
        let pawn = h.node("e4")!
        #expect(pawn.px.x == h.foot("e4").x && pawn.py.x == h.foot("e4").y)
        #expect(pawn.lift.x == 1)
        #expect(h.view.contactCount == 0)
        h.run(2)
        #expect(pawn.lift.x == 0 && h.view.contactCount == 1)
    }

    // MARK: Notes, orientation, contrast, accessibility

    @Test("Right-drag draws an arrow, right-click marks and unmarks, any click clears")
    func notes() {
        let h = Harness()
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("f3"))
        #expect(h.view.arrows == [BoardArrow(from: Harness.sq("g1"), to: Harness.sq("f3"))])
        h.view.rightPointerDown(at: h.center("e4"))
        h.view.rightPointerUp(at: h.center("e4"))
        #expect(h.view.markedSquares == [Harness.sq("e4")])
        h.view.rightPointerDown(at: h.center("e4"))
        h.view.rightPointerUp(at: h.center("e4"))
        #expect(h.view.markedSquares.isEmpty)
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("f3"))
        #expect(h.view.arrows.isEmpty)
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("f3"))
        h.view.rightPointerDown(at: h.center("d4"))
        h.view.rightPointerUp(at: h.center("d4"))
        h.view.pointerDown(at: h.center("a5"), time: 0)
        #expect(h.view.arrows.isEmpty && h.view.markedSquares.isEmpty)
    }

    @Test("Turning the board cuts every piece to its new square with no animation")
    func orientation() {
        let h = Harness()
        var model = h.model
        model.orientation = .black
        h.view.setModel(model, animated: true)
        #expect(!h.view.needsFrames)
        for square in Square.all {
            guard let node = h.view.nodes[square] else { continue }
            #expect(node.px.x == h.view.foot(square).x && node.py.x == h.view.foot(square).y)
        }
        #expect(h.view.square(at: CGPoint(x: 5, y: 5)) == Harness.sq("h8"))
    }

    @Test("Increase Contrast whitens the light pieces and thickens marks by half a point")
    func increaseContrast() {
        let plain = BoardPalette(.graphite)
        let strong = BoardPalette(.graphite, increasedContrast: true)
        #expect(strong.pieceLight == SRGB(hex: 0xFFFFFF) && plain.pieceLight == BoardTheme.green.colors.pieceLight)
        #expect(plain.markExtra == 0 && strong.markExtra == 0.5)
        let h = Harness()
        h.view.increaseContrastOverride = true
        h.view.rightPointerDown(at: h.center("e4"))
        h.view.rightPointerUp(at: h.center("e4"))
        let ring = h.view.stage.marksLayer.sublayers?.compactMap { $0 as? CAShapeLayer }.last
        #expect(ring?.lineWidth == Metrics.Marks.ringStroke + 0.5)
    }

    @Test("The board is 64 elements read as square and piece, and an arriving move is announced")
    func accessibility() {
        let h = Harness()
        let children = h.view.accessibilityChildren() as? [BoardSquareElement]
        #expect(children?.count == 64)
        let label = { (name: String) in children?.first { $0.square == Harness.sq(name) }?.accessibilityLabel() }
        #expect(label("e2") == "e2, white pawn")
        #expect(label("e4") == "e4, empty")
        #expect(label("g8") == "g8, black knight")
        var next = h.model
        next.position = h.model.position.applying(Move(uci: "e2e4")!)!
        h.view.playArrivingMove(Move(uci: "e2e4")!, resulting: next)
        h.run(2)
        #expect(label("e4") == "e4, white pawn")
        #expect(label("e2") == "e2, empty")
        let move = Move(uci: "g1f3")!
        #expect(Announcement.text(move, before: .start, resulting: nil, check: true, yourMove: true) == "Knight to f3. Check. Your move.")
        let castle = Position(fen: ruyLopezCastle)!
        #expect(Announcement.text(Move(uci: "e1g1")!, before: castle, resulting: nil, check: false, yourMove: false) == "Castles kingside.")
    }

    @Test("Stepping back allows no move, and the board cuts to the earlier position")
    func earlier() {
        let h = Harness()
        var model = h.model
        model.viewingEarlier = true
        h.view.setModel(model, animated: false)
        h.view.pointerDown(at: h.center("e2"), time: 0)
        #expect(h.view.press == nil && h.view.selection == nil)
        var other = model
        other.position = Position(fen: captureFEN)!
        h.view.setModel(other, animated: false)
        #expect(!h.view.needsFrames)
        #expect(h.node("e5") != nil && h.node("f3") != nil && h.node("e2") == nil)
    }

    @Test("A step glides the pieces, and cuts under Reduce Motion")
    func stepGlides() {
        for reduce in [false, true] {
            let h = Harness(reduce: reduce)
            var model = h.model
            model.viewingEarlier = true
            h.view.setModel(model, animated: false)
            var next = model
            next.position = Position.start.applying(Move(uci: "e2e4")!)!
            next.lastMove = Move(uci: "e2e4")
            h.view.stepModel(next)
            #expect(h.view.needsFrames == !reduce)
            h.run(2)
            #expect(h.node("e4") != nil && h.node("e2") == nil)
            #expect(!h.view.needsFrames)
            #expect(h.backend.scheduled.isEmpty)
        }
    }

    @Test("A press on a piece while an earlier move shows tells the app, and on an empty square does not")
    func pressLookingBack() {
        let h = Harness()
        var model = h.model
        model.viewingEarlier = true
        h.view.setModel(model, animated: false)
        h.press("e4")
        #expect(h.lookingBackPresses == 0)
        h.press("e2")
        #expect(h.lookingBackPresses == 1)
        #expect(h.view.press == nil && h.view.selection == nil)
        model.viewingEarlier = false
        h.view.setModel(model, animated: false)
        h.press("e2")
        #expect(h.lookingBackPresses == 1)
    }

    @Test("The sprites are drawn off the main thread at launch")
    func spritesArrive() async {
        let h = Harness()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            h.view.spritesArrived = {
                h.view.spritesArrived = nil
                c.resume()
            }
            h.view.setFrameSize(NSSize(width: 44 * 8, height: 44 * 8))
        }
        #expect(h.view.sprites?.request.square == 44)
    }
}
