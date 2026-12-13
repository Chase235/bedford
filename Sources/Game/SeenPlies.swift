import Foundation
import Rules

/// For each Lichess game, the ply count last drawn on this device's screen. A game opened on a later ply holds a move
/// the player has not seen here, and that move plays in.
@MainActor
public final class SeenPlies {
    public static let key = "bedford.seenPlies"
    private let defaults: UserDefaults?
    private var plies: [String: Int]

    /// Nil keeps the record in memory only, as tests and the demo do.
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        plies = defaults?.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
    }

    public subscript(id: String) -> Int? { plies[id] }

    public func drew(_ ply: Int, in id: String) {
        guard plies[id] != ply else { return }
        plies[id] = ply
        defaults?.set(plies, forKey: Self.key)
    }

    public func keep(only ids: Set<String>) {
        let kept = plies.filter { ids.contains($0.key) }
        guard kept.count != plies.count else { return }
        plies = kept
        defaults?.set(plies, forKey: Self.key)
    }
}

/// The opponent's move this device has not drawn: the position before it, the move before that, and the move.
public struct UnseenArrival: Sendable, Hashable {
    public var before: Position
    public var previous: Move?
    public var move: Move

    public init(before: Position, previous: Move?, move: Move) {
        self.before = before
        self.previous = previous
        self.move = move
    }
}

extension GameSnapshot {
    public func unseenArrival(seen: Int?) -> UnseenArrival? {
        guard kind != .local, result == nil, placedMove == nil, let move = moves.last, positions.count == moves.count + 1,
            positions[moves.count].sideToMove == playerSide
        else { return nil }
        if let seen, seen >= moves.count { return nil }
        return UnseenArrival(before: positions[moves.count - 1], previous: moves.dropLast().last, move: move)
    }
}
