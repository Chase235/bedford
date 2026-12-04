import Foundation

extension AppModel {
    static let sidebarHintKey = "bedford.sidebarHintSaid"

    static var sidebarHintWords: String {
        "Sidebar hidden. \(CommandID.toggleRail.shortcut?.display ?? "Cmd-S") shows it."
    }

    /// The first time the sidebar is ever hidden, the status line says how to bring it back, once. Only a board has a
    /// status line, so with the overview showing the line waits for the first hide that has one. Runs with no stored
    /// defaults say nothing and write nothing.
    func hintSidebarHidden() {
        guard let defaults, !defaults.bool(forKey: Self.sidebarHintKey) else { return }
        switch surface {
        case .game:
            guard play != nil else { return }
            say(Self.sidebarHintWords)
        case .review, .watch:
            guard replaySession != nil else { return }
            replaySession?.announcement = Self.sidebarHintWords
            Task { await refreshReplay() }
        case .overview, .puzzle:
            return
        }
        defaults.set(true, forKey: Self.sidebarHintKey)
    }
}
