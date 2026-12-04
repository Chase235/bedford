import AppKit
@testable import Board
import Design
import Rules
import Testing

@MainActor
@Suite("Board")
struct BoardTestNames {
    @Test("Every piece sprite stays inside its square and stands 12 hundredths above its base")
    func spritesStandOnTheBaseline() {
        for square in [44.0, 89.0, 104.0] {
            let set = PieceLab.render(SpriteRequest(square: square, scale: 2))
            let n = Int(square * 2)
            for kind in PieceKind.allCases {
                for side in PieceSide.allCases {
                    let image = set.piece(kind, side).image
                    #expect(image.width == n && image.height == n)
                    let data = CFDataGetBytePtr(image.dataProvider!.data!)!
                    var lowest = -1
                    for y in 0..<n where (0..<n).contains(where: { data[(y * n + $0) * 4 + 3] >= 128 }) { lowest = y }
                    let above = Double(n - 1 - lowest) / Double(n)
                    #expect(abs(above - Metrics.Pieces.baseline) <= 0.02, "\(kind) \(side) at \(square)")
                }
            }
        }
    }

    @Test("A release faster than 300 pt a second is projected forward by no more than one square")
    func flickProjection() {
        let q: CGFloat = 89
        #expect(DragMath.projected(from: .zero, velocity: CGPoint(x: 0, y: 299), q: q) == nil)
        let slow = DragMath.projected(from: .zero, velocity: CGPoint(x: 0, y: 301), q: q)!
        #expect(abs(slow.y - 301 * 0.499) < 0.5 || slow.y == q)
        let big = 1000.0 as CGFloat
        let free = DragMath.projected(from: .zero, velocity: CGPoint(x: 400, y: 0), q: big)!
        #expect(abs(free.x - 400 * 0.499) < 0.5)
        let fast = DragMath.projected(from: CGPoint(x: 10, y: 10), velocity: CGPoint(x: 3000, y: 4000), q: q)!
        #expect(abs(hypot(fast.x - 10, fast.y - 10) - q) < 1e-6)
        #expect(Motion.projectedDistance(velocity: 1000) > 498 && Motion.projectedDistance(velocity: 1000) < 500)
    }

    @Test("A release within a quarter square of a legal square counts as on it")
    func magnet() {
        for side in Side.allCases {
            let g = BoardGeometry(q: 100, orientation: side)
            let e4 = Harness.sq("e4")
            let r = g.rect(e4)
            let legal: Set<Square> = [e4]
            let near = CGPoint(x: r.maxX + 24, y: r.midY)
            let far = CGPoint(x: r.maxX + 26, y: r.midY)
            #expect(DragMath.destination(at: near, legal: legal, geometry: g) == e4)
            #expect(DragMath.destination(at: far, legal: legal, geometry: g) == nil)
            #expect(DragMath.destination(at: CGPoint(x: r.midX, y: r.minY - 24), legal: legal, geometry: g) == e4)
            #expect(DragMath.destination(at: CGPoint(x: r.midX, y: r.minY - 26), legal: legal, geometry: g) == nil)
        }
    }

    @Test("A press that travels under 3 pt is still a click")
    func dragThreshold() {
        let h = Harness()
        h.press("e2")
        let from = h.center("e2")
        h.view.pointerDragged(to: CGPoint(x: from.x + 2.9, y: from.y), time: h.time)
        #expect(h.view.press?.dragging == false)
        h.view.pointerUp(at: CGPoint(x: from.x + 2.9, y: from.y), time: h.time)
        h.run(1)
        #expect(h.made.isEmpty)
        #expect(h.view.selection?.square == Harness.sq("e2"))
        h.press("d2")
        h.view.pointerDragged(to: CGPoint(x: h.center("d2").x + 3, y: h.center("d2").y), time: h.time)
        #expect(h.view.press?.dragging == true)
    }

    @Test("At rest nothing is drawn and no display link runs")
    func idleIsStill() {
        let cases: [(String, (Harness) -> Void)] = [
            ("legal drag", { $0.drag("e2", to: "e4") }),
            ("illegal drop", { $0.drag("g1", to: "g5") }),
            ("click click", { $0.press("e2"); $0.view.pointerUp(at: $0.center("e2"), time: $0.time); $0.press("e4"); $0.view.pointerUp(at: $0.center("e4"), time: $0.time) }),
            ("typed", { $0.view.playTypedMove(Move(uci: "e2e4")!) }),
            ("arriving", { h in
                var next = h.model
                next.position = h.model.position.applying(Move(uci: "e2e4")!)!
                h.view.playArrivingMove(Move(uci: "e2e4")!, resulting: next)
            }),
        ]
        for (name, act) in cases {
            let h = Harness()
            act(h)
            h.run(3)
            #expect(!h.view.needsFrames, "\(name) still needs frames")
            #expect(h.view.isAtRest, "\(name) is not at rest")
            #expect(!h.view.displayLinkIsRunning && h.view.wakeTimer == nil && h.view.scheduled.isEmpty)
        }
    }
}
