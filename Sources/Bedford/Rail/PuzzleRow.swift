import Foundation

extension RailBuilder {
    static let puzzleRowID = "puzzle.next"

    static func puzzleInProgress(_ model: AppModel) -> Bool {
        guard case .puzzle = model.surface, let state = model.puzzles.state else { return false }
        return !state.isOver
    }

    /// The Puzzles list's one group: a row that opens the next puzzle, or names the one on the board. Its second line
    /// is the player's rating.
    static func puzzleSection(_ model: AppModel) -> RailSection {
        let second = PuzzleWords.rating(model.puzzles.rating)
        let isOpen: Bool = { if case .puzzle = model.surface { return true } else { return false } }()
        let title = puzzleInProgress(model) ? "Continue puzzle" : CommandID.nextPuzzle.title
        let item = RailItem(
            id: puzzleRowID, kind: .finished, mark: nil, title: title, number: nil, secondLine: second,
            timeLeft: nil, isActive: isOpen, isDimmed: false, isFinished: false, opens: .puzzle,
            speech: title + ", " + second, position: nil, lastMove: nil, side: .white)
        return RailSection(title: "Puzzles", items: [item])
    }
}

extension RailBuilder {
    /// The overview's message for Puzzles. It offers the row's own action, and points at the sidebar only while the
    /// sidebar is there.
    static func puzzleMessage(_ model: AppModel) -> OverviewContent {
        let row = puzzleSection(model).items[0]
        let note = model.railIsShown ? "Open Next puzzle in the sidebar." : nil
        return .message(RailMessage(title: "Puzzles", note: note, actions: [(.nextPuzzle, row.title)]))
    }
}

extension RailOpen {
    /// What the Puzzles row does, for the overview's button.
    static func nextPuzzle(model: AppModel, openURL: (URL) -> Void) -> Task<Void, Never>? {
        run(RailBuilder.puzzleSection(model).items[0], model: model, openURL: openURL)
    }
}
