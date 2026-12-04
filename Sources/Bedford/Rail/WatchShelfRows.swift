import Foundation

/// An action row that closes the rail's list.
struct RailTail: Hashable, Sendable {
    var action: RailAction
    var title: String
    var key: String?

    /// The closing action's place in the keyboard walk. No game has this id.
    static let focus = "rail.tail"
}

extension RailBuilder {
    static let keptTitle = "Kept"
    static let monthTitle = "This month"
    static let allGamesTitle = "All games"

    /// A library or kept game as a row. Names and the year only, as Watch's rows always were.
    static func shelfItem(_ game: LibraryRow, active: String?) -> RailItem {
        let year = game.year.map(String.init) ?? "Undated"
        let second = game.hasClocks ? year + " · clock times" : year
        return RailItem(
            id: game.id, kind: .finished, mark: nil, title: surnames(game.title), number: nil, secondLine: second,
            timeLeft: game.year.map(String.init), isActive: game.id == active, isDimmed: false, isFinished: false,
            opens: .watch, speech: game.title + ", " + second, position: game.finalPosition, lastMove: game.lastMove,
            side: .white)
    }

    /// Watch's groups once something is kept or the library outgrows one month: Kept, then This month. Nil leaves
    /// the list as it was, the whole library by era. A kept game is listed once, under Kept.
    static func shelfSections(_ model: AppModel) -> [RailSection]? {
        guard !model.kept.isEmpty || model.libraryIsShelved else { return nil }
        let active: String? = {
            switch model.surface {
            case .watch(let id), .review(let id): id
            case .game, .overview, .puzzle: nil
            }
        }()
        var sections: [RailSection] = []
        if !model.kept.isEmpty {
            sections.append(RailSection(title: keptTitle, items: model.kept.map { shelfItem($0, active: active) }))
        }
        let keptIDs = Set(model.kept.map(\.id))
        let rest = (model.libraryIsShelved ? model.shelfRows : model.library).filter { !keptIDs.contains($0.id) }
        if model.libraryIsShelved {
            if !rest.isEmpty { sections.append(RailSection(title: monthTitle, items: rest.map { shelfItem($0, active: active) })) }
            return sections
        }
        var order: [String] = []
        var byEra: [String: [RailItem]] = [:]
        for game in rest {
            if byEra[game.era] == nil { order.append(game.era) }
            byEra[game.era, default: []].append(shelfItem(game, active: active))
        }
        return sections + order.map { RailSection(title: $0, items: byEra[$0] ?? []) }
    }

    /// All games closes Watch's list while the list is a shelf. It opens the finder, names only.
    static func shelfTail(_ model: AppModel) -> RailTail? {
        guard model.railView == .watch, model.libraryIsShelved else { return nil }
        return RailTail(action: .allGames, title: allGamesTitle, key: CommandID.findFamousGame.shortcut?.display)
    }
}

extension RailContent {
    /// What the arrow keys walk in the list: the rows, then the closing action.
    var focusStops: [String] { items.map(\.id) + (tail == nil ? [] : [RailTail.focus]) }
}

extension RailPanel {
    static var tailFocus: String { RailTail.focus }
}
