import Rules

/// The snapshot states for a move made without fumbling: a question before a draw offer, a question before leaving the
/// engine, and a look back at an earlier move with its one way home.
@MainActor
enum SnapshotMoves {
    static let states = ["ask-draw", "ask-leave", "back-to-now"]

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
        default:
            return false
        }
    }
}
