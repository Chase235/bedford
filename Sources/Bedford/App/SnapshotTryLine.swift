import Rules

/// The snapshot state "trying": a move placed in the demo's correspondence game, then a reply and an answer tried.
@MainActor
enum SnapshotTryLine {
    static let line = ["Qd2", "Nbd7", "O-O-O"]

    static func arrange(_ model: AppModel) async -> Bool {
        guard await model.openGame(id: "dm1lowtm"), await Snapshot.settle({ model.play != nil }) else { return false }
        guard var position = model.play?.board.position else { return false }
        for (index, san) in line.enumerated() {
            guard let move = position.move(san: san), let next = position.applying(move) else { return false }
            position = next
            await model.place(move)
            let wanted = index + 1
            let landed = await Snapshot.settle {
                wanted == 1 ? model.play?.board.placedMove != nil : model.play?.tried?.count == wanted
            }
            guard landed else { return false }
        }
        return true
    }
}
