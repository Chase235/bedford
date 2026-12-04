import AppKit
import Design
import Rules

class QuietLayer: CALayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

final class QuietShape: CAShapeLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

final class QuietText: CATextLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

struct RenderEnv: Equatable {
    var q: CGFloat
    var height: CGFloat
    var reduce: Bool
}

/// A piece is three layers. The body lives with the pieces and the two shadows live under every body, so a
/// shadow never lands on a piece. Positions are the foot, in points from the board's top left.
@MainActor
final class PieceNode {
    var kind: PieceKind
    let side: Side
    let body = QuietLayer()
    let contact = QuietLayer()
    let cast = QuietLayer()

    var px: SpringState
    var py: SpringState
    var lift = SpringState(0, spec: .lift)
    var gone = SpringState(0, spec: .exit)
    var dissolve = 1.0
    var held = false
    var row = 0
    var boost: CGFloat = 0
    var lowerPending = false
    var onContact: (() -> Void)?
    var victim: PieceNode?
    var travel: (from: CGPoint, to: CGPoint)?
    private var hasSprite = false
    private var rest: (image: CGImage?, scale: CGFloat)?
    /// The body drawn at the lifted scale, so a held piece grows without softening. It shows past half a lift.
    private var heldBody: (image: CGImage?, scale: CGFloat)?
    private var showingHeld = false
    private var drawn: Drawn?
    /// How many times the layers were written, for tests that hold a resting board to none.
    private(set) var layerWrites = 0

    /// What the layers were last given, so a piece that has not changed costs no layer writes.
    private struct Drawn: Equatable {
        var x: Double, y: Double, lift: Double, gone: Double, dissolve: Double
        var held: Bool, row: Int, boost: CGFloat, env: RenderEnv
    }

    init(kind: PieceKind, side: Side, at foot: CGPoint) {
        self.kind = kind
        self.side = side
        px = SpringState(foot.x, spec: .snap)
        py = SpringState(foot.y, spec: .snap)
        body.allowsGroupOpacity = false
    }

    func attach(pieces: CALayer, shadows: CALayer) {
        shadows.addSublayer(contact)
        shadows.addSublayer(cast)
        pieces.addSublayer(body)
    }

    func detach() {
        body.removeFromSuperlayer()
        contact.removeFromSuperlayer()
        cast.removeFromSuperlayer()
    }

    var pos: CGPoint { CGPoint(x: px.x, y: py.x) }

    func setSpec(_ spec: SpringSpec) {
        px.spec = spec
        py.spec = spec
    }

    func moveTo(_ p: CGPoint, spec: SpringSpec) {
        setSpec(spec)
        px.target = p.x
        py.target = p.y
    }

    func cutTo(_ p: CGPoint) {
        px.cut(to: p.x)
        py.cut(to: p.y)
    }

    var isActive: Bool {
        held || !px.isSettled(0.02, 0.2) || !py.isSettled(0.02, 0.2) || !lift.isSettled(0.002, 0.02)
            || !gone.isSettled(0.002, 0.02)
    }

    var isClear: Bool { gone.x >= 0.99 }

    func step(_ dt: Double) {
        px.step(dt)
        py.step(dt)
        lift.step(dt)
        gone.step(dt)
        if !held {
            if px.isSettled(0.02, 0.2) { px.land() }
            if py.isSettled(0.02, 0.2) { py.land() }
        }
        if lift.isSettled(0.002, 0.02) { lift.land() }
        if gone.isSettled(0.002, 0.02) { gone.land() }
    }

    func risePoints(_ env: RenderEnv) -> Double {
        env.reduce ? 0 : max(lift.x, 0) * Double(Lift.lifted.rise * env.q)
    }

    func setSprites(_ set: SpriteSet, scale: CGFloat) {
        hasSprite = true
        drawn = nil
        rest = (set.piece(kind, PieceSide(side)).image, scale)
        showingHeld = false
        for (layer, sprite) in [
            (body, set.piece(kind, PieceSide(side))), (contact, set.contactShadow(kind)), (cast, set.castShadow(kind)),
        ] {
            layer.contents = sprite.image
            layer.contentsScale = scale
            layer.bounds = CGRect(origin: .zero, size: sprite.size)
            layer.anchorPoint = CGPoint(
                x: sprite.foot.x / sprite.size.width, y: (sprite.size.height - sprite.foot.y) / sprite.size.height)
        }
    }

    func setHeldSprites(_ set: SpriteSet?) {
        heldBody = set.map { ($0.piece(kind, PieceSide(side)).image, CGFloat($0.request.scale)) }
        drawn = nil
    }

    func render(_ env: RenderEnv) {
        guard hasSprite else { return }
        let now = Drawn(
            x: px.x, y: py.x, lift: lift.x, gone: gone.x, dissolve: dissolve, held: held, row: row, boost: boost, env: env)
        guard now != drawn else { return }
        drawn = now
        layerWrites += 1
        let l = CGFloat(min(max(lift.x, 0), 1))
        let sharp = l > 0.5 && heldBody != nil && !env.reduce
        if sharp != showingHeld, let face = sharp ? heldBody : rest {
            showingHeld = sharp
            body.contents = face.image
            body.contentsScale = face.scale
        }
        let g = CGFloat(min(max(gone.x, 0), 1))
        let presence = CGFloat(dissolve) * (1 - g)
        let x = px.x
        let y = env.height - py.x
        let rise = env.reduce ? 0 : l * Lift.lifted.rise * env.q
        let grow = env.reduce ? 1 : 1 + l * (Lift.lifted.scale - 1)
        let shrink = 1 - 0.1 * g
        body.position = CGPoint(x: x, y: y + rise)
        body.transform = CATransform3DMakeScale(grow * shrink, grow * shrink, 1)
        body.opacity = Float(presence)
        let drop = Lift.rest.contactShadow?.offset ?? 1
        let cast = Lift.lifted.castShadow
        contact.position = CGPoint(x: x, y: y - drop)
        contact.opacity = Float(presence * (1 - l))
        self.cast.position = CGPoint(x: x, y: y - l * (cast?.offset ?? 0.1) * env.q)
        self.cast.opacity = Float(presence * l)
        body.zPosition = l > 0.02 || held ? 100 + CGFloat(row) + boost : CGFloat(row)
    }
}
