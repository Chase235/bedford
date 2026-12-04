import AppKit
import Foundation
import Review
import Rules

/// The one place Copy game touches the system pasteboard.
@MainActor
enum GamePasteboard {
    static func write(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension Library {
    static func row(id: String, record: GameRecord) -> LibraryRow {
        let year = year(record)
        return LibraryRow(
            id: id, title: names(record), year: year, era: era(for: year),
            hasClocks: record.moves.contains { $0.clock != nil },
            finalPosition: record.positions.last ?? record.start, lastMove: record.moves.last?.move)
    }
}

extension AppModel {
    // The shelf and the kept list

    /// Chooses the month's games and reads the kept ones. Called when the library loads, so the shelf holds still
    /// for as long as the app stays open.
    func loadShelf() async {
        let month = WatchShelf.month(of: clock.date())
        shelf = WatchShelf.pick(library.map { ($0.id, $0.era) }, year: month.year, month: month.month)
        if let store = keptStore { keptGames = await Task.detached { store.read() }.value }
        let games = keptGames
        let known = library
        kept = await Task.detached {
            games.compactMap { game in
                known.first { $0.id == game.id }
                    ?? (try? PGN.parse(game.pgn).first).map { Library.row(id: game.id, record: $0) }
            }
        }.value
    }

    /// The month's rows, in the library's order.
    public var shelfRows: [LibraryRow] {
        let chosen = Set(shelf)
        return library.filter { chosen.contains($0.id) }
    }

    /// True while the list is a shelf: the library holds more than one month's worth.
    public var libraryIsShelved: Bool { library.count > WatchShelf.size }

    public func isKept(_ id: String) -> Bool { kept.contains { $0.id == id } }

    /// A game opened in Watch, or from a PGN file. A game of the player's own is not a Watch game.
    var keepable: ReplayState? {
        guard let replay, replay.mode == .watch || replay.id.hasPrefix("file:") else { return nil }
        return replay
    }

    /// Nil when the open game cannot be kept, else whether it is kept.
    var keepState: Bool? { keepable.map { isKept($0.id) } }

    /// Keeps the open game, or stops keeping it. The score is stored with it.
    public func toggleKeep() async {
        guard keepable != nil, let held = replaySession else { return }
        let words: String
        if isKept(held.id) {
            keptGames.removeAll { $0.id == held.id }
            kept.removeAll { $0.id == held.id }
            words = "No longer kept."
        } else {
            keptGames.append(KeptGame(id: held.id, pgn: PGN.write([held.record])))
            kept.append(Library.row(id: held.id, record: held.record))
            words = "Kept. It stays at the top of Watch."
        }
        keptStore?.write(keptGames)
        replaySession?.announcement = words
        await refreshReplay()
    }

    /// Opens a kept game the library does not hold, from its stored score, through the same viewing permit.
    func openKept(id: String) async -> ReplayOutcome {
        guard let game = keptGames.first(where: { $0.id == id }) else { return .refused("That game is not in the library.") }
        guard let record = await Task.detached(operation: { try? PGN.parse(game.pgn).first }).value else {
            let words = "This kept game could not be read. Open its file again, then keep it again."
            notice = words
            return .refused(words)
        }
        return await openReplay(id: id, mode: .watch, record: record, bottom: .white)
    }

    // Copy game

    /// The open game as plain text, or nil when no finished game is open under a viewing permit. A game in progress
    /// never gives one, so its position cannot leave the app this way.
    var gameText: String? {
        guard let held = replaySession, held.permit.isValid, let replay else { return nil }
        return GameText.text(players: RecordView.surnames(replay), record: held.record)
    }

    public func copyGame() async {
        guard let text = gameText else { return }
        copyText(text)
        replaySession?.announcement = "Copied the game."
        await refreshReplay()
    }

    // Commands

    func shelfAvailable(_ id: CommandID) -> Bool {
        switch id {
        case .keepGame: keepable != nil
        case .findFamousGame: !library.isEmpty
        case .copyGame: replay != nil
        default: false
        }
    }

    func shelfTitle(_ id: CommandID) -> String {
        if id == .keepGame, let open = keepable, isKept(open.id) { return "Stop keeping this game" }
        return id.title
    }

    func runShelf(_ id: CommandID) async {
        switch id {
        case .keepGame: await toggleKeep()
        case .findFamousGame: viewRequest = .findFamous
        case .copyGame: await copyGame()
        default: break
        }
    }
}
