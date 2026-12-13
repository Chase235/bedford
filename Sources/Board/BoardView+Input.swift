import AppKit
import Design
import Rules

extension BoardView {
    var interactive: Bool {
        model.movableSide != nil && !model.viewingEarlier && !model.isFinished && model.sendState != .sending
            && sent == nil && !resultLocked
    }

    /// How far a held piece's body stands above the pointer: the pointer is the piece's foot, and the sprite's
    /// anchor is the middle of its square.
    var heldOffset: CGFloat { geometry.q * (0.5 - Metrics.Pieces.baseline) }

    var homeSquare: Square {
        Square(file: 4, rank: model.movableSide == .black ? 6 : 1) ?? Square(file: 4, rank: 1)!
    }

    /// Whether the board holds a picker, a piece in hand or a selection, so an Escape that reached the app first has
    /// something of the board's to let go.
    public var isHolding: Bool { promotion != nil || press != nil || selection != nil }

    var myTurn: Bool { model.movableSide == model.position.sideToMove }

    func legalDestinations(from square: Square, node: PieceNode) -> (set: Set<Square>, aliases: [Square: Square]) {
        guard myTurn || model.kind == .realTime, let delegate else { return ([], [:]) }
        let legal = delegate.board(self, legalDestinationsFrom: square)
        var aliases: [Square: Square] = [:]
        if node.kind == .king {
            for (rookSquare, piece) in model.position.pieces
            where piece.kind == .rook && piece.side == node.side && rookSquare.rank == square.rank {
                let file = rookSquare.file > square.file ? square.file + 2 : square.file - 2
                if let target = Square(file: file, rank: square.rank), legal.contains(target) {
                    aliases[rookSquare] = target
                }
            }
        }
        return (legal, aliases)
    }

    // MARK: Pointer

    public func pointerDown(at viewPoint: CGPoint, time: Double) {
        let pt = boardPoint(viewPoint)
        clearNotes()
        delegate?.boardDidPress(self)
        guard !resultLocked else { return }
        if let promotion {
            if let cell = promotion.cells.first(where: { $0.rect.contains(pt) }) { finishPromotion(cell.kind) }
            return
        }
        if cursor != nil {
            cursor = nil
            refreshMarks()
        }
        if model.viewingEarlier, let square = geometry.square(at: pt), model.position.piece(at: square) != nil {
            delegate?.boardDidPressPieceLookingBack(self)
            return
        }
        guard interactive else { return }
        let square = geometry.square(at: pt)
        if let sel = selection, let square {
            let dest = sel.legal.contains(square) ? square : sel.aliases[square]
            if let dest, sel.legal.contains(dest) {
                clickMove(sel, to: dest)
                return
            }
        }
        adoptTriedSide(at: square)
        if let placed = model.placedMove, square == placed.to, let node = nodes[placed.to] {
            pickUpPlaced(placed, node: node, at: pt, time: time)
            return
        }
        guard let square, let candidate = model.position.piece(at: square) ?? nodes[square].map({ Piece(kind: $0.kind, side: $0.side) }),
            candidate.side == model.movableSide
        else {
            let chose = selection != nil && square != nil && square != selection?.square
            deselect()
            refreshMarks()
            if chose { refuseMove() }
            return
        }
        if model.placedMove != nil { takeBackPlaced(notify: true) }
        // Picking up another piece replaces a premove. The premoved piece itself comes back to be moved again.
        var from = square
        if let premove = model.premove {
            if square == premove.to { from = premove.from }
            clearPremove()
        }
        guard let node = nodes[from], node.side == model.movableSide else {
            deselect()
            return
        }
        beginPress(node, at: from, pt, time, fromPlaced: nil)
    }

    func beginPress(_ node: PieceNode, at square: Square, _ pt: CGPoint, _ time: Double, fromPlaced: Move?) {
        warmSound()
        let legal = legalDestinations(from: square, node: node)
        let was = selection?.node === node
        if let old = selection, old.node !== node { old.node.lift.target = 0 }
        selection = Selection(square: square, node: node, legal: legal.set, aliases: legal.aliases)
        node.boost = 0
        node.lift.target = 1
        press = Press(
            node: node, from: square, down: pt, wasSelected: was, legal: legal.set, aliases: legal.aliases,
            samples: [(time, pt)], fromPlaced: fromPlaced)
        refreshMarks()
        updateDriver()
    }

    func pickUpPlaced(_ placed: Move, node: PieceNode, at pt: CGPoint, time: Double) {
        stashedPlaced = placed
        model.placedMove = nil
        if placed.promotion != nil { setKind(node, .pawn) }
        node.held = true
        syncPieces(to: model.position.pieces, animated: true)
        node.held = false
        node.lift.target = 1
        beginPress(node, at: placed.from, pt, time, fromPlaced: placed)
    }

    func clickMove(_ sel: Selection, to dest: Square) {
        if isPromotion(from: sel.square, to: dest) {
            openPromotion(from: sel.square, to: dest, node: sel.node, dragged: false, click: true)
            return
        }
        commit(Move(from: sel.square, to: dest), node: sel.node, style: .click, dragged: false)
    }

    public func pointerDragged(to viewPoint: CGPoint, time: Double) {
        guard press != nil else { return }
        let pt = boardPoint(viewPoint)
        // Edited in place: a copy of the press would copy its samples on every event.
        press?.samples.append((time, pt))
        if let count = press?.samples.count, count > 10 { press?.samples.removeFirst() }
        if let p = press, !p.dragging, hypot(pt.x - p.down.x, pt.y - p.down.y) >= Motion.dragThreshold {
            press?.dragging = true
            p.node.held = true
            p.node.setSpec(.follow)
        }
        if let p = press, p.dragging {
            let y = pt.y - heldOffset
            p.node.px.target = pt.x
            p.node.py.target = y
            if reduceMotion {
                p.node.px.cut(to: pt.x)
                p.node.py.cut(to: y)
            }
            let over = DragMath.destination(at: pt, legal: p.legal, aliases: p.aliases, geometry: geometry)
            if over != landing {
                landing = over
                refreshMarks()
            }
        }
        updateDriver()
    }

    public func pointerUp(at viewPoint: CGPoint, time: Double) {
        guard var p = press else { return }
        press = nil
        let pt = boardPoint(viewPoint)
        p.samples.append((time, pt))
        let node = p.node
        if !p.dragging {
            if p.fromPlaced != nil {
                restorePlaced(node: node)
            } else if p.wasSelected {
                deselect()
            } else if p.legal.isEmpty {
                node.lift.target = 0
                selection = nil
                refreshMarks()
            }
            updateDriver()
            return
        }
        node.held = false
        landing = nil
        let v = DragMath.velocity(p.samples)
        let speed = hypot(v.x, v.y)
        var dest = DragMath.destination(at: pt, legal: p.legal, aliases: p.aliases, geometry: geometry)
        if dest == nil, let carried = DragMath.projected(from: pt, velocity: v, q: geometry.q) {
            dest = DragMath.destination(at: carried, legal: p.legal, aliases: p.aliases, geometry: geometry)
        }
        if let dest, dest != p.from {
            if isPromotion(from: p.from, to: dest) {
                openPromotion(from: p.from, to: dest, node: node, dragged: true, click: false)
                return
            }
            commit(
                Move(from: p.from, to: dest), node: node, style: .drag(thrown: speed > Motion.snapThrownSpeed),
                dragged: true)
            return
        }
        if geometry.square(at: pt) == p.from {
            if p.fromPlaced != nil {
                stashedPlaced = nil
                delegate?.boardDidTakeBackPlacedMove(self)
                travel(node, to: foot(p.from), spec: .snap)
                node.lift.target = 0
                selection = nil
            } else {
                travel(node, to: foot(p.from), spec: .snap)
                if p.wasSelected {
                    node.lift.target = 0
                    selection = nil
                }
            }
            refreshMarks()
            updateDriver()
            return
        }
        if p.fromPlaced != nil {
            restorePlaced(node: node)
        } else {
            travel(node, to: foot(p.from), spec: .home)
            node.lift.target = 0
            selection = nil
        }
        refreshMarks()
        updateDriver()
        if geometry.square(at: pt) != nil { refuseMove() }
    }

    /// Tells the app a move was refused, on a turn when a move was there to make.
    func refuseMove() {
        guard myTurn || model.kind == .realTime else { return }
        delegate?.boardDidRefuseMove(self)
    }

    /// Puts a picked-up placed piece back on its placed square, keeping the placed move.
    func restorePlaced(node: PieceNode) {
        guard let placed = stashedPlaced else { return }
        stashedPlaced = nil
        model.placedMove = placed
        node.held = false
        node.lift.target = 0
        selection = nil
        syncPieces(to: effectivePieces(model), animated: true)
        refreshMarks()
        updateDriver()
    }

    /// Takes a placed move back. The app calls it when the player's Escape reaches `boardDidPressEscape`.
    public func takeBackPlacedMove() { takeBackPlaced(notify: false) }

    func clearPremove() {
        guard model.premove != nil else { return }
        model.premove = nil
        syncPieces(to: effectivePieces(model), animated: true)
        delegate?.boardDidClearPremove(self)
        refreshMarks()
        updateDriver()
    }

    func takeBackPlaced(notify: Bool) {
        guard model.placedMove != nil else { return }
        model.placedMove = nil
        syncPieces(to: effectivePieces(model), animated: true)
        if notify { delegate?.boardDidTakeBackPlacedMove(self) }
        refreshMarks()
        updateDriver()
    }

    func deselect() {
        if let s = selection, press == nil { s.node.lift.target = 0 }
        selection = nil
        refreshMarks()
        updateDriver()
    }

    /// Drops whatever the hand holds. The piece goes home unless it has no home left.
    func cancelHand(home: Bool) {
        if let p = press {
            p.node.held = false
            if home, nodes[p.from] === p.node {
                travel(p.node, to: foot(p.from), spec: .home)
                p.node.lift.target = 0
            }
        }
        if let s = selection, press == nil, nodes[s.square] === s.node { s.node.lift.target = 0 }
        press = nil
        selection = nil
        landing = nil
        refreshMarks()
        updateDriver()
    }

    // MARK: Notes

    public func rightPointerDown(at viewPoint: CGPoint) {
        rightDown = geometry.square(at: boardPoint(viewPoint))
    }

    public func rightPointerUp(at viewPoint: CGPoint) {
        defer { rightDown = nil }
        guard let from = rightDown, let to = geometry.square(at: boardPoint(viewPoint)) else { return }
        if from == to {
            if !markedSquares.insert(to).inserted { markedSquares.remove(to) }
        } else {
            let arrow = BoardArrow(from: from, to: to)
            if let at = arrows.firstIndex(of: arrow) { arrows.remove(at: at) } else { arrows.append(arrow) }
        }
        refreshMarks()
    }

    // MARK: Keyboard

    /// Option with an arrow key moves the target frame.
    public func steer(dx: Int, dy: Int) {
        guard interactive, promotion == nil else { return }
        let start = cursor ?? selection?.square
        guard let from = start else {
            cursor = homeSquare
            steering = true
            refreshMarks()
            announceCursor()
            return
        }
        let column = min(7, max(0, geometry.column(from) + dx))
        let row = min(7, max(0, geometry.row(from) + dy))
        cursor = geometry.square(column: column, row: row)
        steering = true
        refreshMarks()
        announceCursor()
    }

    func announceCursor() {
        guard let c = cursor else { return }
        var words = squareDescription(c)
        if selection?.legal.contains(c) == true { words += ", legal" }
        say(words)
    }

    /// Focus puts the cursor on a square so Space has somewhere to act, but the frame stays hidden until the player steers.
    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, cursor == nil, press == nil, interactive {
            cursor = selection?.square ?? homeSquare
            refreshMarks()
        }
        return accepted
    }

    public override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted, cursor != nil {
            cursor = nil
            refreshMarks()
        }
        return accepted
    }

    /// The VoiceOver press on a square: the frame goes there and Space acts.
    func activate(_ square: Square) -> Bool {
        guard interactive, promotion == nil else { return false }
        cursor = square
        steering = true
        refreshMarks()
        space()
        return true
    }

    /// Space picks up the piece under the target frame, puts it down on a marked square, or lets go on its own.
    public func space() {
        guard interactive, promotion == nil, let c = cursor else { return }
        delegate?.boardDidPress(self)
        warmSound()
        if let sel = selection {
            if c == sel.square {
                deselect()
                return
            }
            let dest = sel.legal.contains(c) ? c : sel.aliases[c]
            if let dest, sel.legal.contains(dest) {
                if isPromotion(from: sel.square, to: dest) {
                    openPromotion(from: sel.square, to: dest, node: sel.node, dragged: false, click: false)
                } else {
                    commit(Move(from: sel.square, to: dest), node: sel.node, style: .typed, dragged: false)
                }
                return
            }
        }
        adoptTriedSide(at: c)
        guard let picked = nodes[c], picked.side == model.movableSide else {
            if selection != nil { refuseMove() }
            return
        }
        if let old = selection, old.node !== picked { old.node.lift.target = 0 }
        if model.placedMove != nil, model.placedMove?.to != c { takeBackPlaced(notify: true) }
        var from = c
        if let premove = model.premove {
            if c == premove.to { from = premove.from }
            clearPremove()
        }
        guard let node = nodes[from], node.side == model.movableSide else { return }
        let legal = legalDestinations(from: from, node: node)
        selection = Selection(square: from, node: node, legal: legal.set, aliases: legal.aliases)
        node.boost = 0
        node.lift.target = 1
        warmSound()
        refreshMarks()
        say("Holding \(squareDescription(from))")
        updateDriver()
    }

    /// Escape lets go in steps: the picker, the hand, the selection, the frame, then the app's own Escape.
    @discardableResult
    public func escape() -> Bool {
        if let open = promotion {
            promotion = nil
            closePicker()
            cancelPromotion(open)
            return true
        }
        if let p = press {
            press = nil
            landing = nil
            p.node.held = false
            if p.fromPlaced != nil {
                restorePlaced(node: p.node)
            } else {
                travel(p.node, to: foot(p.from), spec: .home)
                p.node.lift.target = 0
                selection = nil
            }
            refreshMarks()
            updateDriver()
            return true
        }
        if let sel = selection {
            let displaced = hypot(sel.node.px.target - foot(sel.square).x, sel.node.py.target - foot(sel.square).y) > 0.5
            if displaced { travel(sel.node, to: foot(sel.square), spec: .home) }
            deselect()
            cursor = nil
            refreshMarks()
            return true
        }
        if steering {
            cursor = nil
            refreshMarks()
            return true
        }
        cursor = nil
        delegate?.boardDidPressEscape(self)
        return false
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        pointerDown(at: point, time: event.timestamp)
        refreshCursor(at: point)
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointerDragged(to: point, time: event.timestamp)
        refreshCursor(at: point)
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointerUp(at: point, time: event.timestamp)
        refreshCursor(at: point)
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        rightPointerDown(at: convert(event.locationInWindow, from: nil))
    }

    public override func rightMouseUp(with event: NSEvent) {
        rightPointerUp(at: convert(event.locationInWindow, from: nil))
    }

    public override func keyDown(with event: NSEvent) {
        // Escape lets go of one thing a press, so a held key stops at the first.
        if event.keyCode == 53, event.isARepeat { return }
        if !handleKey(code: event.keyCode, flags: event.modifierFlags, characters: event.charactersIgnoringModifiers) {
            super.keyDown(with: event)
        }
    }

    static let promotionKeys: [String: PieceKind] = ["q": .queen, "r": .rook, "b": .bishop, "n": .knight]

    /// Returns false for a key the board leaves to the responder chain. Option with an arrow steers and nothing else does.
    func handleKey(code: UInt16, flags raw: NSEvent.ModifierFlags, characters: String?) -> Bool {
        let flags = raw.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        if flags.contains(.command) || flags.contains(.control) { return false }
        if promotion != nil, flags.isSubset(of: [.shift]), let key = characters?.lowercased(),
            let kind = Self.promotionKeys[key]
        {
            finishPromotion(kind)
            return true
        }
        switch code {
        case 53:
            escape()
        case 49:
            space()
        case 123 where flags == .option:
            steer(dx: -1, dy: 0)
        case 124 where flags == .option:
            steer(dx: 1, dy: 0)
        case 125 where flags == .option:
            steer(dx: 0, dy: 1)
        case 126 where flags == .option:
            steer(dx: 0, dy: -1)
        default:
            return false
        }
        return true
    }
}
