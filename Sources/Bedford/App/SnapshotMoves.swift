import Rules

/// The snapshot states for a move made without fumbling: a question before a draw offer, a question before leaving the
/// engine, and a look back at an earlier move with its one way home.
@MainActor
enum SnapshotMoves {
    static let states = ["ask-draw", "ask-leave", "back-to-now", "notation-jump", "notation-moved-on"]

    static func arrange(_ state: String, model: AppModel, stage: StageView) async -> Bool {
        switch state {
        case "ask-draw":
            guard await model.openGame(id: "dm1lowtm"), await Snapshot.settle({ model.play != nil }) else { return false }
            await stage.run(.offerDraw)
            stage.sync()
            return stage.statusLine.content.actions.map(\.title) == ["Offer", "Cancel"]
        case "ask-leave":
            guard await model.showEngineGameDemo() else { return false }
            await model.run(.openOverview)
            stage.sync()
            return model.leaveAsk
        case "back-to-now":
            guard await model.openGame(id: "dm0rapid"), await Snapshot.settle({ model.play != nil }) else { return false }
            await model.step(.back)
            await model.step(.back)
            stage.sync()
            return model.play?.isViewingEarlier == true
        case "notation-jump":
            guard await model.openGame(id: "dm0rapid"), await Snapshot.settle({ model.play != nil }) else { return false }
            stage.record.step(toPly: 3)
            stage.sync()
            return model.play?.ply == 3
        case "notation-moved-on":
            // The demo opponent answers a second after the move, so the answer arrives while the board is back.
            guard await model.openGame(id: "dm0rapid"), await Snapshot.settle({ model.play != nil }),
                let board = model.play?.board, board.movableSide == board.position.sideToMove,
                let move = board.position.legalMoves().first
            else { return false }
            let count = model.play?.plyCount ?? 0
            await model.place(move)
            guard await Snapshot.settle({ model.play?.plyCount == count + 1 }) else { return false }
            model.showGame(atPly: 3)
            guard await Snapshot.settle({ model.play?.plyCount == count + 2 && model.play?.hasMovedOn == true }) else { return false }
            stage.sync()
            return true
        default:
            return false
        }
    }
}
