import AppKit
import Design
import QuartzCore

/// One board travelling between its tile and its place.
@MainActor
final class TravelRun {
    let direction: TileTravel.Direction
    let travel: TileTravel
    let tileID: String
    let token: Int
    let savedAnchor: CGPoint
    var monitor: Any?
    var order: [NSView] = []

    init(direction: TileTravel.Direction, travel: TileTravel, tileID: String, token: Int, savedAnchor: CGPoint) {
        self.direction = direction
        self.travel = travel
        self.tileID = tileID
        self.token = token
        self.savedAnchor = savedAnchor
    }
}

/// The board grows out of its tile and shrinks back into it (spec/05). One transform on the board's layer and one
/// opacity on the grid's carry it, on the one spring, so the grid has no timing of its own. Nothing is laid out per
/// frame and nothing is left animating once the board lands.
extension StageView {
    static let travelKey = "travel"

    var isTravelling: Bool { travelRun != nil }
    var travelDirection: TileTravel.Direction? { travelRun?.direction }
    var travelPath: TileTravel? { travelRun?.travel }

    /// A tile asked for its game. The board grows from it when the game opens.
    func tileWillOpen(_ id: String) { tileHint = id }

    /// The open that a tile began has ended. One that never left the overview was refused, and nothing travels.
    func tileOpenEnded() {
        if model.surface == .overview { tileHint = nil }
    }

    func installTravel() {
        overviewContainer.wantsLayer = true
        boardView.wantsLayer = true
        overview.willOpenTile = { [weak self] id in self?.tileWillOpen(id) }
        overview.openEnded = { [weak self] in self?.tileOpenEnded() }
    }

    static func tileID(of boardID: String?) -> String? {
        guard let boardID else { return nil }
        for prefix in ["play.", "replay."] where boardID.hasPrefix(prefix) { return String(boardID.dropFirst(prefix.count)) }
        return nil
    }

    /// The tile's board square in the stage's coordinates, when the tile is in the grid and in view.
    func tileRect(of id: String) -> CGRect? {
        guard let rect = overview.boardRect(of: id) else { return nil }
        return rect.offsetBy(dx: overviewContainer.frame.minX, dy: overviewContainer.frame.minY)
    }

    // MARK: Deciding

    /// Called at the end of a sync, after the parts took their visibility from the surface.
    func travelSync(leaving: String?, surface: Surface, showsBoard: Bool) {
        let animates = hasSynced && !reduceMotion
        if surface == .overview {
            if let last = lastSurface, last != .overview {
                tileHint = nil
                let id = Self.tileID(of: leaving)
                let canShow = !overviewContainer.isHidden && !overview.isHidden
                if animates, canShow, let id, let tile = tileRect(of: id), travelRun == nil || travelRun?.tileID == id {
                    beginTravel(.closing, tileID: id, tile: tile)
                } else {
                    cutTravel()
                }
            }
        } else if showsBoard {
            let id = Self.tileID(of: shownBoardID)
            if let hint = tileHint {
                tileHint = nil
                if animates, hint == id, let tile = tileRect(of: hint), travelRun == nil || travelRun?.tileID == hint {
                    beginTravel(.opening, tileID: hint, tile: tile)
                } else {
                    cutTravel()
                }
            } else if let run = travelRun, run.direction == .closing || run.tileID != id {
                cutTravel()
            }
        } else {
            if tileHint != nil { overviewContainer.isHidden = false } else { cutTravel() }
        }
        if travelRun != nil { applyTravelVisibility() }
    }

    /// While the board travels it stands over the grid, the grid is still there to fade, and the strips, coordinates
    /// and status line wait for the board to land.
    func applyTravelVisibility() {
        boardView.isHidden = false
        overviewContainer.isHidden = false
        for part in [coordinates, topStrip, bottomStrip, statusLine] as [NSView] { part.isHidden = true }
    }

    // MARK: Travelling

    func beginTravel(_ direction: TileTravel.Direction, tileID: String, tile: CGRect) {
        guard let layer = boardView.layer, let gridLayer = overviewContainer.layer else { return }
        let travel = TileTravel(tile: tile, rest: boardView.frame)
        let opening = direction == .opening
        var fromTransform = opening ? travel.transform(at: 0) : CATransform3DIdentity
        var fromOpacity: Float = opening ? 1 : 0
        let anchor: CGPoint
        if let old = travelRun {
            fromTransform = layer.presentation()?.transform ?? old.travel.transform(at: old.direction == .opening ? 0 : 1)
            fromOpacity = gridLayer.presentation()?.opacity ?? (old.direction == .opening ? 1 : 0)
            anchor = old.savedAnchor
            if let monitor = old.monitor { NSEvent.removeMonitor(monitor) }
            layer.removeAnimation(forKey: Self.travelKey)
            gridLayer.removeAnimation(forKey: Self.travelKey)
        } else {
            anchor = layer.anchorPoint
            centerAnchor(of: layer)
        }
        let order = travelRun?.order ?? subviews
        travelTokens += 1
        let run = TravelRun(direction: direction, travel: travel, tileID: tileID, token: travelTokens, savedAnchor: anchor)
        travelRun = run
        run.order = order
        raiseBoard()
        applyTravelVisibility()
        run.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            nonisolated(unsafe) let heard = event
            MainActor.assumeIsolated { self?.travelInput(heard) }
            return event
        }

        let spring = opening ? Motion.relayout : Motion.exit
        func animation(_ path: String, from: Any, to: Any) -> CASpringAnimation {
            let move = CASpringAnimation(perceptualDuration: spring.perceptualDuration, bounce: 0)
            move.keyPath = path
            move.fromValue = from
            move.toValue = to
            move.duration = move.settlingDuration
            move.fillMode = .forwards
            move.isRemovedOnCompletion = false
            return move
        }
        let toTransform = opening ? CATransform3DIdentity : travel.transform(at: 0)
        let board = animation("transform", from: NSValue(caTransform3D: fromTransform), to: NSValue(caTransform3D: toTransform))
        let grid = animation("opacity", from: fromOpacity, to: opening ? Float(0) : Float(1))
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, token = run.token] in
            MainActor.assumeIsolated { self?.finishTravel(token) }
        }
        layer.add(board, forKey: Self.travelKey)
        gridLayer.add(grid, forKey: Self.travelKey)
        CATransaction.commit()
    }

    /// Draws the opening at one pose with no animation, for a still.
    @discardableResult
    func previewTravel(at pose: CGFloat, of id: String) -> Bool {
        guard let layer = boardView.layer, let gridLayer = overviewContainer.layer, let tile = tileRect(of: id) else { return false }
        cutTravel()
        let travel = TileTravel(tile: tile, rest: boardView.frame)
        travelTokens += 1
        travelRun = TravelRun(
            direction: .opening, travel: travel, tileID: id, token: travelTokens, savedAnchor: layer.anchorPoint)
        centerAnchor(of: layer)
        travelRun?.order = subviews
        raiseBoard()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = travel.transform(at: pose)
        gridLayer.opacity = travel.gridOpacity(at: pose)
        CATransaction.commit()
        applyTravelVisibility()
        return true
    }

    /// The board stands over the grid while it travels. The views are sorted in place, so none leaves the window and
    /// the keyboard stays where it was.
    private func raiseBoard() {
        guard let grid = subviews.firstIndex(of: overviewContainer) else { return }
        var ranks: [ObjectIdentifier: Double] = [:]
        for (index, view) in subviews.enumerated() { ranks[ObjectIdentifier(view)] = Double(index) }
        ranks[ObjectIdentifier(boardView)] = Double(grid) + 0.5
        sort(ranks)
    }

    private func restoreOrder(_ order: [NSView]) {
        var ranks: [ObjectIdentifier: Double] = [:]
        for (index, view) in order.enumerated() { ranks[ObjectIdentifier(view)] = Double(index) }
        sort(ranks)
    }

    private func sort(_ ranks: [ObjectIdentifier: Double]) {
        var held = ranks
        withUnsafeMutablePointer(to: &held) { pointer in
            sortSubviews({ first, second, context in
                let ranks = context!.assumingMemoryBound(to: [ObjectIdentifier: Double].self).pointee
                let a = ranks[ObjectIdentifier(first)] ?? 0, b = ranks[ObjectIdentifier(second)] ?? 0
                return a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
            }, context: UnsafeMutableRawPointer(pointer))
        }
    }

    private func centerAnchor(of layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = layer.frame
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.frame = frame
        CATransaction.commit()
    }

    // MARK: Landing

    private func finishTravel(_ token: Int) {
        guard travelRun?.token == token else { return }
        cutTravel()
        sync()
    }

    /// Ends any travel where it stands: nothing animates, the board is at rest, and the next sync shows what the
    /// surface asks for.
    func cutTravel() {
        guard let run = travelRun else { return }
        travelRun = nil
        if let monitor = run.monitor { NSEvent.removeMonitor(monitor) }
        for layer in [boardView.layer, overviewContainer.layer] { layer?.removeAnimation(forKey: Self.travelKey) }
        restoreOrder(run.order)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let layer = boardView.layer {
            layer.transform = CATransform3DIdentity
            let frame = layer.frame
            layer.anchorPoint = run.savedAnchor
            layer.frame = frame
        }
        overviewContainer.layer?.opacity = 1
        CATransaction.commit()
    }

    /// Lands the travel at once and shows the surface as it stands.
    func landTravel() {
        guard travelRun != nil else { return }
        cutTravel()
        sync()
    }

    /// A press on the board or a key lands the board at once. The event goes on to act as it would at rest, and a
    /// command key goes on to the menu, which may reverse the travel from where the picture is.
    func travelInput(_ event: NSEvent) {
        guard let run = travelRun, event.window === window else { return }
        if event.type == .keyDown {
            if !event.modifierFlags.contains(.command) { landTravel() }
        } else {
            let point = convert(event.locationInWindow, from: nil)
            if boardView.frame.contains(point) || run.travel.tile.contains(point) { landTravel() }
        }
    }
}
