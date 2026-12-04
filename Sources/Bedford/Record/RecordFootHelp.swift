import Foundation

/// What resting on a button of Moves' foot says, in plain words. The titles and keys are the command table's.
enum RecordFootHelp {
    static func words(for kind: GameActionKind, opponent: String?) -> String {
        let them = opponent ?? "your opponent"
        switch kind {
        case .send: return with("Send the placed move", .sendMove)
        case .takeBackMove: return with("Take back the placed move", .takeBackMove)
        case .offerDraw: return "Ask \(them) for a draw"
        case .askTakeback: return "Ask \(them) for a takeback"
        case .resign: return "Resign this game"
        case .abort: return "Abort this game"
        case .acceptDraw: return "Accept the draw"
        case .declineDraw: return "Decline the draw"
        case .acceptTakeback: return "Accept the takeback"
        case .declineTakeback: return "Decline the takeback"
        case .review: return "Open this game in Review"
        case .clearLine: return "Clear the moves you tried"
        case .claimWin: return "Claim the win, as \(them) has left"
        case .claimDraw: return "Claim a draw, as \(them) has left"
        }
    }

    static func evaluate(running: Bool) -> String {
        running ? CommandID.stopEvaluation.helpWords : CommandID.evaluate.helpWords
    }

    static func analyse(running: Bool) -> String {
        running ? "Stop the analysis" : CommandID.analyseGame.helpWords
    }

    static let playPause = CommandID.playPause.helpWords
    static let copyGame = CommandID.copyGame.helpWords

    private static func with(_ text: String, _ id: CommandID) -> String {
        id.shortcut.map { text + ", " + $0.display } ?? text
    }
}

extension CommandID {
    /// The title and the key, as a tool tip reads them.
    var helpWords: String { [title, shortcut?.display].compactMap { $0 }.joined(separator: ", ") }
}
