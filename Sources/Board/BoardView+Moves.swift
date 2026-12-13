import AppKit
import Design
import QuartzCore
import Rules

enum MoveStyle {
    case drag(thrown: Bool)
    case click
    case opponent
    case typed
}

struct VisualMove {
    var move: Move
    var node: PieceNode
    var victim: PieceNode?
    var rook: (node: PieceNode, from: Square, to: Square)?
    var priorKind: PieceKind
}

extension BoardView {
    func applyVisual(_ move: Move, base: Position, node: PieceNode) -> VisualMove {
        if nodes[move.from] === node { nodes[move.from] = nil }
        var victim: PieceNode?
        if let taken = base.capturedSquare(for: move), let v = nodes.removeValue(forKey: taken) {
            victim = v
            exiting.append(v)
        }
        var rook: (PieceNode, Square, Square)?
        if let r = base.castlingRookMove(for: move), let rn = nodes.removeValue(forKey: r.from) {
            nodes[r.to] = rn
            rn.row = geometry.row(r.to)
            rook = (rn, r.from, r.to)
        }
        let prior = node.kind
        if let kind = move.promotion { setKind(node, kind) }
        nodes[move.to] = node
        node.row = geometry.row(move.to)
        node.boost = 0
        return VisualMove(move: move, node: node, victim: victim, rook: rook, priorKind: prior)
    }

    func travel(_ node: PieceNode, to point: CGPoint, spec: SpringSpec) {
        if reduceMotion { dissolve(node, to: point) } else { node.moveTo(point, spec: spec) }
    }

    /// Reduce Motion: a cross-dissolve between the two places in place of a spring.
    func dissolve(_ node: PieceNode, to point: CGPoint) {
        if hypot(point.x - node.px.x, point.y - node.py.x) < 0.5 {
            node.cutTo(point)
            return
        }
        let ghost = PieceNode(kind: node.kind, side: node.side, at: node.pos)
        ghost.row = node.row
        ghost.lift.cut(to: node.lift.x)
        if let sprites { ghost.setSprites(sprites, scale: scale) }
        ghost.setHeldSprites(heldSprites)
        ghost.attach(pieces: stage.piecesLayer, shadows: stage.shadowsLayer)
        ghost.render(env)
        node.cutTo(point)
        node.dissolve = 0
        if let contact = node.onContact {
            node.onContact = nil
            after(Motion.reducedDissolve / 2) { contact() }
        }
        tween(Motion.reducedDissolve, curve: nil) { [weak node, weak self] t in
            node?.dissolve = t
            ghost.dissolve = 1 - t
            if let env = self?.env { ghost.render(env) }
        } done: { [weak node] in
            node?.dissolve = 1
            ghost.detach()
        }
    }

    /// Carries a move out. `onLand` runs at contact, which is when the sound, the haptic and the marks arrive.
    @discardableResult
    func launch(
        _ move: Move, base: Position, node nodeIn: PieceNode?, style: MoveStyle, check: Bool, haptic: Bool,
        onLand: @escaping () -> Void
    ) -> VisualMove? {
        guard let node = nodeIn ?? nodes[move.from] else { return nil }
        let vm = applyVisual(move, base: base, node: node)
        node.victim = vm.victim
        selection = nil
        landing = nil
        let target = foot(move.to)
        let start = node.pos
        let hasVictim = vm.victim != nil
        let event: SoundEvent = check ? .check : vm.rook != nil ? .castle : hasVictim ? .capture : .move
        let weight = vm.priorKind.weight
        node.onContact = { [weak self] in
            guard let self else { return }
            self.contactCount += 1
            self.markLanding()
            self.play(event, weight: weight, haptic: haptic, capture: hasVictim)
            onLand()
        }
        let rookSpec: SpringSpec
        var cutIn = false
        node.held = false
        switch style {
        case .drag(let thrown):
            node.lift.target = hasVictim ? 1 : 0
            node.lowerPending = hasVictim
            travel(node, to: target, spec: thrown ? .snapThrown : .snap)
            rookSpec = .snap
        case .click, .opponent:
            node.lift.target = 1
            node.travel = (start, target)
            travel(node, to: target, spec: .arrive)
            rookSpec = .arrive
        case .typed:
            node.cutTo(target)
            node.lift.cut(to: 1)
            node.lift.target = hasVictim ? 1 : 0
            node.lowerPending = hasVictim
            rookSpec = .arrive
            cutIn = true
        }
        if let rook = vm.rook {
            after(Motion.beat) { [weak self] in
                guard let self else { return }
                rook.node.boost = 50
                let point = self.foot(rook.to)
                if cutIn {
                    rook.node.cutTo(point)
                } else if self.reduceMotion {
                    self.dissolve(rook.node, to: point)
                } else {
                    rook.node.lift.target = 1
                    rook.node.moveTo(point, spec: rookSpec)
                    rook.node.travel = (rook.node.pos, point)
                }
            }
        }
        refreshMarks()
        updateDriver()
        return vm
    }

    // MARK: Moves the app hands over

    /// Plays a move that arrived from the opponent.
    public func playArrivingMove(_ move: Move, resulting model: BoardModel) {
        playRemote(move, resulting: model, style: .opponent)
    }

    /// Plays the player's own typed or steered move: the piece cuts to its square, lifted, and lowers.
    /// The board treats it as any move of the player's, so a correspondence move is placed.
    public func playTypedMove(_ move: Move) {
        adoptTriedSide(at: move.from)
        guard let node = nodes[move.from] else { return }
        commit(move, node: node, style: .typed, dragged: false, notify: false)
    }

    /// Shows a move the player has not seen. The earlier position stays, waits a beat, then the move plays. Under
    /// Reduce Motion nothing travels: the board cuts to the move and its marks fade in once.
    public func showUnseenMove(_ move: Move, resulting model: BoardModel) {
        settleInFlight()
        unseenCount += 1
        guard !reduceMotion else {
            let before = self.model.position
            setModel(model, animated: false)
            stage.tintsLayer.opacity = 0
            tween(Motion.unseenFade, update: { [weak self] t in self?.stage.tintsLayer.opacity = Float(t) }) { [weak self] in
                self?.stage.tintsLayer.opacity = 1
            }
            announce(move, before: before, resulting: model, mine: false, yourMove: model.movableSide == model.position.sideToMove)
            return
        }
        unseenTarget = model
        after(Motion.unseenBeat) { [weak self] in
            guard let self, let target = self.unseenTarget else { return }
            self.unseenTarget = nil
            self.playRemote(move, resulting: target, style: .opponent)
        }
    }

    /// A landing holds `lastLanding` for the result beat, so a result that comes with one waits for it.
    func markLanding() {
        lastLanding = clock
        landingToken += 1
        let token = landingToken
        after(Motion.resultBeat, keep: true) { [weak self] in
            if self?.landingToken == token { self?.lastLanding = nil }
        }
    }

    func playRemote(_ move: Move, resulting new: BoardModel, style: MoveStyle) {
        let now = timeSource()
        let outrunning = lastArrival.map { now - $0 < Motion.skipWindow } ?? false
        lastArrival = now
        settleInFlight()
        if outrunning {
            let before = model.position
            model.placedMove = nil
            model.premove = nil
            sent = nil
            stashedPlaced = nil
            setModel(new, animated: false)
            announce(
                move, before: before, resulting: new, mine: false,
                yourMove: new.movableSide == new.position.sideToMove)
            return
        }
        let wasAir = model.placedMove != nil || model.premove != nil || sent != nil || stashedPlaced != nil
        model.placedMove = nil
        model.premove = nil
        sent = nil
        stashedPlaced = nil
        if wasAir { syncPieces(to: model.position.pieces, animated: false) }
        let base = model.position
        let mine = new.movableSide == new.position.sideToMove
        let before = base
        guard let node = nodes[move.from] else {
            setModel(new, animated: false)
            return
        }
        let target = new
        let old = model
        model = target
        markCheck(old, target, animated: true)
        launch(move, base: base, node: node, style: style, check: target.checkSquare != nil, haptic: false) { [weak self] in
            guard let self else { return }
            let plates = shown.plates
            self.shown = Shown(target)
            self.shown.plates = plates
            self.refreshMarks()
            self.applyPlates(target.resultPlates, animated: true)
            self.announce(move, before: before, resulting: target, mine: false, yourMove: mine)
        }
        revalidateHand()
    }

    // MARK: The player's own moves

    func commit(_ move: Move, node: PieceNode, style: MoveStyle, dragged: Bool, notify: Bool = true) {
        let base = model.position
        let mine = model.movableSide == base.sideToMove
        let after = base.applying(move)
        let check = after?.isCheck ?? false
        let kingSquare = after.flatMap { position in
            position.pieces.first { $0.value.kind == .king && $0.value.side == position.sideToMove }?.key
        }
        stashedPlaced = nil
        if !mine {
            model.premove = move
        } else if model.kind == .correspondence {
            model.placedMove = move
        } else {
            sent = SentMove(move: move, base: base.key, after: after?.key)
        }
        let sentMove = move
        launch(move, base: base, node: node, style: style, check: check, haptic: dragged) { [weak self] in
            guard let self else { return }
            if self.sent?.move == sentMove { self.sent?.landed = true }
            if mine, self.model.kind == .realTime { self.shown.lastMove = sentMove }
            self.shown.check = check ? kingSquare : nil
            self.refreshMarks()
            self.announce(sentMove, before: base, resulting: nil, mine: true, yourMove: false, check: check)
        }
        if notify { delegate?.board(self, didMake: move, dragged: dragged) }
        refreshMarks()
    }

    func isPromotion(from: Square, to: Square) -> Bool {
        guard let piece = model.position.piece(at: from), piece.kind == .pawn else { return false }
        return to.rank == (piece.side == .white ? 7 : 0)
    }

    func openPromotion(from: Square, to: Square, node: PieceNode, dragged: Bool, click: Bool) {
        node.held = false
        travel(node, to: foot(to), spec: click ? .arrive : .snap)
        node.lift.target = 1
        landing = nil
        var open = Promotion(from: from, to: to, node: node, dragged: dragged, click: click, cells: [])
        open.cells = pickerCells(open)
        promotion = open
        refreshMarks()
        delegate?.board(self, needsPromotionFrom: from, to: to)
        updateDriver()
    }

    func pickerCells(_ open: Promotion) -> [(rect: CGRect, kind: PieceKind)] {
        guard let sprites else { return [] }
        stage.removePicker()
        return stage.buildPicker(at: open.to, side: open.node.side, sprites: sprites)
    }

    func rebuildPicker(_ open: Promotion) {
        promotion?.cells = pickerCells(open)
    }

    /// Ends a promotion the delegate was asked about. Nil cancels the move and the piece goes home.
    public func finishPromotion(_ kind: PieceKind?) {
        guard let open = promotion else { return }
        promotion = nil
        closePicker()
        guard let kind else {
            cancelPromotion(open)
            return
        }
        commit(
            Move(from: open.from, to: open.to, promotion: kind), node: open.node,
            style: open.click ? .click : .drag(thrown: false), dragged: open.dragged)
    }

    func cancelPromotion(_ open: Promotion) {
        open.node.lift.target = 0
        travel(open.node, to: foot(open.from), spec: .home)
        selection = nil
        refreshMarks()
        updateDriver()
    }

    func closePicker() {
        guard let layer = stage.releasePicker() else { return }
        if reduceMotion {
            layer.removeFromSuperlayer()
            return
        }
        tween(SpringResponse.exit.duration, curve: nil, response: .exit) { t in layer.opacity = Float(1 - t) } done: {
            layer.removeFromSuperlayer()
        }
    }
}
