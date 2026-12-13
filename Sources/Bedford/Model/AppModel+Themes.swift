import Board
import Design
import Foundation

/// The views of the Games page, which its chips choose.
public enum GamesChip: String, CaseIterable, Sendable {
    case all, yourMove, waiting, challenges, finished

    public var title: String {
        switch self {
        case .all: "All"
        case .yourMove: "Your move"
        case .waiting: "Waiting"
        case .challenges: "Challenges"
        case .finished: "Finished"
        }
    }
}

/// The views of the Watch page.
public enum WatchChip: String, CaseIterable, Sendable {
    case thisMonth, kept, allGames

    public var title: String {
        switch self {
        case .thisMonth: "This month"
        case .kept: "Kept"
        case .allGames: "All games"
        }
    }
}

/// Every board keeps its own theme under its own key. A board with none takes the default from Settings.
extension AppModel {
    static let boardThemesKey = "bedford.boardThemes"
    static let defaultBoardThemeKey = "bedford.defaultBoardTheme"
    static let pieceSetKey = "bedford.pieceSet"

    /// The key of the board on screen, or nil on the overview.
    public var boardThemeKey: String? {
        switch surface {
        case .game(let id), .review(let id): id
        case .watch(let id): "watch:" + id
        case .puzzle: "puzzle"
        case .overview: nil
        }
    }

    public func boardTheme(for key: String) -> BoardTheme {
        boardThemes[key] ?? defaultBoardTheme
    }

    public var currentBoardTheme: BoardTheme {
        boardThemeKey.map(boardTheme(for:)) ?? defaultBoardTheme
    }

    public func setBoardTheme(_ theme: BoardTheme, for key: String? = nil) {
        guard let key = key ?? boardThemeKey else { return }
        boardThemes[key] = theme
        defaults?.set(boardThemes.mapValues(\.rawValue), forKey: Self.boardThemesKey)
    }

    public func nextBoardTheme() {
        setBoardTheme(currentBoardTheme.next)
    }

    public func setPieceSet(_ set: PieceSet) {
        pieceSet = set
        defaults?.set(set.rawValue, forKey: Self.pieceSetKey)
    }

    public func setDefaultBoardTheme(_ theme: BoardTheme) {
        defaultBoardTheme = theme
        defaults?.set(theme.rawValue, forKey: Self.defaultBoardThemeKey)
    }

    /// New game's choice, kept until the next game Bedford has not seen before arrives in the list.
    public func chooseThemeForNextGame(_ theme: BoardTheme) {
        pendingBoardTheme = theme
    }

    func claimPendingTheme(newIDs: [String]) {
        guard let theme = pendingBoardTheme, let id = newIDs.first(where: { boardThemes[$0] == nil }) else { return }
        setBoardTheme(theme, for: id)
        pendingBoardTheme = nil
    }

    /// Option-Cmd-Right and Option-Cmd-Left step the page's chips, and stop at the ends.
    func stepView(_ by: Int) {
        switch railView {
        case .games:
            let all = GamesChip.allCases
            let index = min(max(0, (all.firstIndex(of: gamesChip) ?? 0) + by), all.count - 1)
            gamesChip = all[index]
        case .watch:
            let all = WatchChip.allCases
            let index = min(max(0, (all.firstIndex(of: watchChip) ?? 0) + by), all.count - 1)
            watchChip = all[index]
        case .puzzles, .journeys:
            break
        }
    }

    func loadBoardThemes() {
        if let raw = defaults?.string(forKey: Self.pieceSetKey), let set = PieceSet(stored: raw) { pieceSet = set }
        if let raw = defaults?.string(forKey: Self.defaultBoardThemeKey), let theme = BoardTheme(rawValue: raw) {
            defaultBoardTheme = theme
        }
        if let stored = defaults?.dictionary(forKey: Self.boardThemesKey) as? [String: String] {
            boardThemes = stored.compactMapValues(BoardTheme.init(rawValue:))
        }
    }
}
