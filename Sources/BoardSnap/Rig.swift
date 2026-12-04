import AppKit
import Board
import Design
import ImageIO
import Rules
import UniformTypeIdentifiers

/// Stands in for the app: holds the game, answers the delegate, and drives the board with scripted pointer events.
@MainActor
final class Rig: BoardDelegate {
    let view: BoardView
    var model: BoardModel
    let q: Int
    let scale: CGFloat
    let appearance: Design.Appearance
    var time = 0.0
    var onFrame: (() -> Void)?
    var escapes = 0

    init(
        q: Int, scale: CGFloat, appearance: Design.Appearance = .graphite, position: Position = .start,
        kind: GameKind = .correspondence, orientation: Side = .white, lastMove: Move? = nil
    ) {
        self.q = q
        self.scale = scale
        self.appearance = appearance
        var model = BoardModel(position: position, orientation: orientation, lastMove: lastMove, movableSide: .white)
        model.kind = kind
        self.model = model
        view = BoardView(model: model)
        view.scaleOverride = scale
        view.reduceMotionOverride = false
        view.increaseContrastOverride = false
        view.drivesItself = false
        view.soundMuted = true
        view.palette = appearance
        view.frame = CGRect(x: 0, y: 0, width: q * 8, height: q * 8)
        view.delegate = self
        view.loadSpritesNow()
        view.setModel(model, animated: false)
    }

    func board(_ board: BoardView, legalDestinationsFrom square: Square) -> Set<Square> {
        Set(model.position.legalMoves(from: square).map(\.to))
    }

    func board(_ board: BoardView, didMake move: Move, dragged: Bool) {
        model = board.model
    }

    func board(_ board: BoardView, needsPromotionFrom from: Square, to: Square) {}

    func boardDidPressEscape(_ board: BoardView) {
        escapes += 1
        guard model.placedMove != nil else { return }
        model.placedMove = nil
        view.setModel(model, animated: true)
    }

    func boardDidTakeBackPlacedMove(_ board: BoardView) {
        model.placedMove = nil
    }

    // MARK: The game

    func resulting(_ move: Move, from old: BoardModel) -> BoardModel {
        let position = old.position.applying(move)!
        var next = old
        next.position = position
        next.lastMove = move
        next.placedMove = nil
        next.premove = nil
        next.sendState = .idle
        next.checkSquare = position.isCheck ? king(of: position.sideToMove, in: position) : nil
        if position.isCheckmate {
            let loser = position.sideToMove
            next.isFinished = true
            next.resultPlates = [loser, loser.opposite].compactMap { side in
                king(of: side, in: position).map { ResultPlate(square: $0, score: side == loser ? .zero : .one) }
            }
        }
        return next
    }

    func king(of side: Side, in position: Position) -> Square? {
        position.pieces.first { $0.value.kind == .king && $0.value.side == side }?.key
    }

    func move(_ san: String) -> Move {
        guard let move = model.position.move(san: san) else { fatalError("illegal in script: \(san)") }
        return move
    }

    /// The player's move reaches the server and is accepted.
    func send() {
        model = view.model
        guard let placed = model.placedMove else { return }
        model = resulting(placed, from: model)
        view.setModel(model, animated: false)
    }

    func confirmSentMove(_ san: String) {
        model = resulting(move(san), from: model)
        view.setModel(model, animated: true)
    }

    func opponent(_ san: String) {
        let move = move(san)
        let next = resulting(move, from: model)
        model = next
        view.playArrivingMove(move, resulting: next)
    }

    func set(_ new: BoardModel) {
        model = new
        view.setModel(new, animated: false)
    }

    // MARK: Pointer

    func center(_ square: Square) -> CGPoint {
        let r = view.squareFrame(square)
        return CGPoint(x: r.midX, y: r.midY)
    }

    func run(_ seconds: Double) {
        var left = seconds
        while left > 1e-9 {
            let dt = min(left, 1.0 / 60)
            view.advance(by: dt)
            time += dt
            onFrame?()
            left -= dt
        }
    }

    func move(pointerTo p: CGPoint, over seconds: Double, from start: CGPoint) {
        let steps = max(1, Int((seconds * 60).rounded()))
        for i in 1...steps {
            let f = CGFloat(i) / CGFloat(steps)
            let at = CGPoint(x: start.x + (p.x - start.x) * f, y: start.y + (p.y - start.y) * f)
            view.pointerDragged(to: at, time: time)
            run(1.0 / 60)
        }
    }

    func press(_ square: Square) {
        view.pointerDown(at: center(square), time: time)
        run(1.0 / 60)
    }

    func drag(_ from: Square, to: Square, seconds: Double = 0.5, hold: Double = 0) {
        let start = center(from)
        press(from)
        move(pointerTo: center(to), over: seconds, from: start)
        if hold > 0 { run(hold) }
        view.pointerUp(at: center(to), time: time)
    }

    /// A release short of `to`, moving fast along the line from `from`, so the flick carries it in.
    func flick(_ from: Square, to: Square, speed: CGFloat) {
        let a = center(from), b = center(to)
        let length = hypot(b.x - a.x, b.y - a.y)
        let d = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        let q = CGFloat(self.q)
        let release = CGPoint(x: b.x - d.x * q, y: b.y - d.y * q)
        let lead = speed * 0.1
        let run = CGPoint(x: release.x - d.x * lead, y: release.y - d.y * lead)
        press(from)
        move(pointerTo: run, over: 0.35, from: a)
        move(pointerTo: release, over: 0.1, from: run)
        view.pointerUp(at: release, time: time)
    }

    func click(_ square: Square) {
        view.pointerDown(at: center(square), time: time)
        run(1.0 / 60)
        view.pointerUp(at: center(square), time: time)
    }
}

func writePNG(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("cannot write \(path)")
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}
