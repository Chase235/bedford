import Rules

extension BoardView {
    /// With a line being tried, the pressed piece's side is the one that moves. A placed move then stands as tried,
    /// and the other side replies from the position after it. Pressing a piece of the first side puts the model back.
    func adoptTriedSide(at square: Square?) {
        guard model.triesLine, interactive, promotion == nil, let square, let node = nodes[square],
            node.side != model.movableSide
        else { return }
        if let before = beforeTriedSide, before.movableSide == node.side {
            beforeTriedSide = nil
            model = before
            deselect()
            refreshMarks()
            return
        }
        var next = model
        if let placed = model.placedMove {
            guard let after = model.position.applying(placed) else { return }
            next.position = after
            next.placedMove = nil
            next.triedMove = placed
        }
        guard next.position.sideToMove == node.side else { return }
        next.movableSide = node.side
        beforeTriedSide = beforeTriedSide ?? model
        model = next
        deselect()
        refreshMarks()
    }
}
