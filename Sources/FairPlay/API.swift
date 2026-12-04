import Rules

/// What the lock closes while a correspondence game is open, from spec/08 D1.
public enum LockPolicy: Sendable, Hashable {
    /// Option B, the brief's first rule: everything closes while any game is in progress.
    case absolute
    /// Option A, the position lock: a game closes only while it holds a position within two plies of a game in progress.
    /// The default since 2026-12-02, because a correspondence player almost always has a game going.
    case position
    /// Option C, Lichess's own line: the engine is closed on a game in progress and open on everything else.
    case lichess
}

public struct GameInProgress: Sendable, Hashable {
    public var id: String
    public var position: Position?
    public var isRealTime: Bool

    public init(id: String, position: Position?, isRealTime: Bool) {
        self.id = id
        self.position = position
        self.isRealTime = isRealTime
    }
}

/// What the lock has learned about the player's games. The caller supplies when it was learned.
public enum Knowledge: Sendable, Hashable {
    case signedOut
    case unknown(String)
    case known(games: [GameInProgress], truncated: Bool)
}

public enum Refusal: Error, Sendable, Hashable {
    case unknown(String)
    case stale
    case truncatedList
    case unreadablePosition
    case gameInProgress
    case realTimeInProgress
    case standingPosition
}

public enum LockChange: Sendable, Hashable {
    case standingSetChanged
}
