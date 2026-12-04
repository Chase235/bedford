import AppKit

/// The pointer as a hand: open over a piece the player can move, closed while one is pressed or carried, as chess.com
/// shows it. Chase's call on 3 December, replacing spec 04's fixed arrow.
extension BoardView {
    func handCursor(at viewPoint: CGPoint) -> NSCursor {
        if press != nil { return .closedHand }
        guard interactive, !resultLocked, promotion == nil, let square = geometry.square(at: boardPoint(viewPoint)),
            let node = nodes[square], node.side == model.movableSide
        else { return .arrow }
        return .openHand
    }

    func refreshCursor(at viewPoint: CGPoint) {
        guard window != nil, bounds.contains(viewPoint) || press != nil else { return }
        handCursor(at: viewPoint).set()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard !trackingAreas.contains(where: { $0.userInfo?["hand"] != nil }) else { return }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .cursorUpdate, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self, userInfo: ["hand": true]))
    }

    public override func mouseMoved(with event: NSEvent) {
        refreshCursor(at: convert(event.locationInWindow, from: nil))
    }

    public override func cursorUpdate(with event: NSEvent) {
        refreshCursor(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseExited(with event: NSEvent) {
        if press == nil { NSCursor.arrow.set() }
    }
}
