import Foundation

/// The two stills of words on a game: the chat card over a game with a note, and the claim after Brandt leaves.
@MainActor
enum WordsStill {
    static func arrange(_ state: String, model: AppModel, stage: StageView) async -> Bool {
        if state == "chat" {
            guard await model.openGame(id: "dm1lowtm"), await Snapshot.settle({ model.play != nil }) else { return false }
            model.setNote("Keep the knight on b3 until the queens are off.")
            guard await Snapshot.settle({ !model.words.chat.isEmpty }) else { return false }
            stage.sync()
            if !stage.column.open(.chat) { stage.overlays.present(.chat) }
            return true
        }
        // Brandt answers twice from the record and leaves on the third move. The count then runs on the demo's clock.
        guard await model.openGame(id: "dm0rapid"), await Snapshot.settle({ model.play != nil }) else { return false }
        for san in ["Qg4", "Nf3", "Bd3"] {
            guard let before = model.play?.plyCount, let move = model.play?.board.position.move(san: san) else { return false }
            await model.place(move)
            if san == "Bd3" { break }
            guard await Snapshot.settle({ (model.play?.plyCount ?? 0) >= before + 2 }) else { return false }
        }
        for _ in 0..<3 {
            if await Snapshot.settle({ model.play?.actions.contains { $0.kind == .claimWin } == true }) { return true }
        }
        return false
    }
}
