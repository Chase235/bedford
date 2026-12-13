import AppKit
@testable import Board
import Design
import Rules

@MainActor
final class Harness: BoardDelegate {
    let view: BoardView
    var model: BoardModel
    let backend = FakeBackend()
    var made: [Move] = []
    var escapes = 0
    var takeBacks = 0
    var premoveClears = 0
    var refusals = 0
    var presses = 0
    var lookingBackPresses = 0
    var legal: ((Square) -> Set<Square>)?
    var time = 0.0
    let q: CGFloat
    /// Rendered once for every test, since a board of its own would render all 280 sounds again.
    static let bank = SoundBank.render()

    init(
        q: Int = 89, fen: String? = nil, kind: GameKind = .realTime, orientation: Side = .white,
        movable: Side? = .white, reduce: Bool = false
    ) {
        self.q = CGFloat(q)
        let position = fen.flatMap { Position(fen: $0) } ?? .start
        var m = BoardModel(position: position, orientation: orientation, movableSide: movable)
        m.kind = kind
        model = m
        let backend = self.backend
        view = BoardView(model: m, soundFactory: {
            SoundBoard(backend: backend, device: FakeDevice(frames: 512), idleSeconds: 30, now: { 0 }, bank: Harness.bank)
        })
        view.scaleOverride = 2
        view.reduceMotionOverride = reduce
        view.increaseContrastOverride = false
        view.drivesItself = false
        view.frame = CGRect(x: 0, y: 0, width: q * 8, height: q * 8)
        view.loadSpritesNow()
        view.delegate = self
        view.setModel(m, animated: false)
        view.timeSource = { [unowned self] in self.time }
    }

    func board(_ board: BoardView, legalDestinationsFrom square: Square) -> Set<Square> {
        if let legal { return legal(square) }
        return Set(model.position.legalMoves(from: square).map(\.to))
    }

    func board(_ board: BoardView, didMake move: Move, dragged: Bool) {
        made.append(move)
        model = board.model
    }

    func board(_ board: BoardView, needsPromotionFrom from: Square, to: Square) {}
    func boardDidPressEscape(_ board: BoardView) { escapes += 1 }
    func boardDidTakeBackPlacedMove(_ board: BoardView) { takeBacks += 1 }
    func boardDidClearPremove(_ board: BoardView) { premoveClears += 1 }
    func boardDidRefuseMove(_ board: BoardView) { refusals += 1 }
    func boardDidPress(_ board: BoardView) { presses += 1 }
    func boardDidPressPieceLookingBack(_ board: BoardView) { lookingBackPresses += 1 }

    static func sq(_ name: String) -> Square { Square(name: name)! }

    func center(_ name: String) -> CGPoint {
        let r = view.squareFrame(Harness.sq(name))
        return CGPoint(x: r.midX, y: r.midY)
    }

    func run(_ seconds: Double) { view.advance(by: seconds); time += seconds }

    func press(_ name: String) {
        view.pointerDown(at: center(name), time: time)
        run(1.0 / 60)
    }

    func carry(to point: CGPoint, from: CGPoint, seconds: Double = 0.4) {
        let steps = max(1, Int(seconds * 60))
        for i in 1...steps {
            let f = CGFloat(i) / CGFloat(steps)
            view.pointerDragged(
                to: CGPoint(x: from.x + (point.x - from.x) * f, y: from.y + (point.y - from.y) * f), time: time)
            run(1.0 / 60)
        }
    }

    func drag(_ from: String, to: String, seconds: Double = 0.4) {
        press(from)
        carry(to: center(to), from: center(from), seconds: seconds)
        view.pointerUp(at: center(to), time: time)
    }

    func node(_ name: String) -> PieceNode? { view.nodes[Harness.sq(name)] }

    func foot(_ name: String) -> CGPoint { view.foot(Harness.sq(name)) }
}

let ruyLopezCastle = "r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 1"
let captureFEN = "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 2"

func near(_ a: Double?, _ b: CGFloat) -> Bool { a.map { abs($0 - Double(b)) < 0.01 } ?? false }

/// Timing measurements mean nothing in a debug build, so they run in release only.
let releaseBuild: Bool = {
    #if DEBUG
    false
    #else
    true
    #endif
}()

/// Lets everything already queued on the main queue run first.
@MainActor
func mainQueueHop() async {
    await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
}
