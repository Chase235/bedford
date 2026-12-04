import Foundation

extension RailMessage {
    static let paletteKeys = CommandID.palette.shortcut?.display ?? "Shift-Cmd-P"
    static let paletteHint = "\(paletteKeys) opens the Command Palette."

    /// The overview of a signed-in player with no game in progress.
    static var noGames: RailMessage {
        RailMessage(title: "No games in progress", note: nil, actions: [(.newGame, "New game")], hint: paletteHint)
    }
}
