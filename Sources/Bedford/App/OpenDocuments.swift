import AppKit
import Lichess

extension AppDelegate {
    /// A PGN file double clicked in Finder or dropped on the Dock icon. Only the first is opened, as with a drop.
    /// A file that arrives before the account and the list are read waits, because the lock closes on an unknown list.
    /// Lichess's sign-in return link also comes here when the player finished in their own browser, not the sheet.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let link = urls.first(where: { $0.scheme == URL(string: LichessConfig().redirectURI)?.scheme }) {
            if sessionStarted { Task { await model.openSignInLink(link) } } else { pendingSignInLink = link }
        }
        guard let url = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "pgn" }) else { return }
        pendingFile = url
        if sessionStarted { Task { await openPendingFile() } }
    }

    /// Opens the waiting file through the same path as a file dropped on the window, so the viewing permit decides.
    @discardableResult
    func openPendingFile() async -> ReplayOutcome? {
        guard let url = pendingFile else { return nil }
        pendingFile = nil
        let outcome = await model.openPGN(file: url)
        shell?.stage.sync()
        return outcome
    }
}
