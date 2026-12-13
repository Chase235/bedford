import Foundation

extension CommandID {
    /// The place a Show command names.
    var place: RailView {
        switch self {
        case .showWatch: .watch
        case .showPuzzles: .puzzles
        case .showJourneys: .journeys
        default: .games
        }
    }
}

extension AppModel {
    /// A click on a route. Games and Watch show their page, closing any board; Puzzles goes straight to a puzzle,
    /// the one in progress if there is one. The returned task is the close or the open.
    @discardableResult
    public func showPlace(_ view: RailView) -> Task<Void, Never>? {
        railView = view
        switch view {
        case .puzzles:
            if case .puzzle = surface, puzzles.lesson == nil { return nil }
            puzzles.lesson = nil
            return Task { @MainActor in _ = await openNextPuzzle() }
        case .journeys:
            journeys.focus = nil
            guard surface != .overview else { return nil }
            return Task { @MainActor in await openOverview() }
        case .games, .watch:
            guard surface != .overview else { return nil }
            return Task { @MainActor in await openOverview() }
        }
    }
}
