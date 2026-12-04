import Foundation

extension Snapshot {
    /// A puzzle from the bundled set with its first move found, so the status line and Moves both have words.
    static func arrangePuzzle(_ model: AppModel) async -> Bool {
        await model.loadLibrary()
        guard await model.openNextPuzzle() == .opened, let run = model.puzzles.run else { return false }
        let line = run.puzzle.record.moves
        if line.count > 2 { await model.puzzleMove(line[1].move) }
        return model.puzzles.state != nil
    }
}
