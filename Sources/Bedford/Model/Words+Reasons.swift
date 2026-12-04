import Foundation

extension Words {
    /// The step a refusal asks for, written from the command table so the key and the menu item cannot drift.
    static var readStep: String {
        let key = CommandID.readList.shortcut?.display ?? ""
        return "press \(key) or choose \(CommandID.readList.title)"
    }

    /// Why the lock keeps places closed while a game is in progress.
    static let lockReason = "This keeps outside help away from your games."

    /// The words on a command or a row the lock keeps closed during a game.
    static let closedInGame = "Closed while a game is in progress"
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
