import Game

extension AppModel {
    /// A game, a replay or a puzzle is on the board.
    var boardIsUp: Bool {
        switch surface {
        case .overview: false
        case .game: play != nil
        case .review, .watch: replay != nil
        case .puzzle: puzzles.state != nil
        }
    }

    public func toggleFocus() {
        if focusIsOn { leaveFocus() } else if boardIsUp { focusIsOn = true }
    }

    public func leaveFocus() {
        if focusIsOn { focusIsOn = false }
    }

    /// Closes the open board so another can take its place. Focus ends after it when no board came.
    func swapBoard() async -> BoardSwap {
        let swap = BoardSwap(self)
        await closeGame()
        closeReplay(announcing: nil)
        return swap
    }
}

/// Held by an opening from the close of one board until it returns.
@MainActor
final class BoardSwap {
    private let model: AppModel

    init(_ model: AppModel) {
        self.model = model
        model.boardSwaps += 1
    }

    func end() {
        model.boardSwaps -= 1
        if model.boardSwaps == 0, model.surface == .overview { model.leaveFocus() }
    }
}

extension GameSnapshot {
    /// True while the game's one line has no news: it says whose move it is, or that a move was sent.
    var isQuiet: Bool {
        guard notice == nil, result == nil, premove == nil, offers.drawOfferedBy == nil, offers.takebackProposedBy == nil else { return false }
        switch sendState {
        case .none, .sent: return true
        case .sending: return kind != .correspondence
        case .placed, .refused: return false
        }
    }
}
