/// Where the board stands in a game in progress: at the game as it stands, or back at an earlier move. Reading back
/// through your own game uses no engine, so the fair-play lock has nothing to say about it. `count` is always the
/// number of moves played, leaving out a move that is placed and not sent.
public struct LookBack: Sendable, Hashable {
    public private(set) var ply: Int?
    /// How many moves the game held when the player last saw it as it stands.
    public private(set) var seen: Int

    public init(count: Int = 0) {
        ply = nil
        seen = count
    }

    public var isLive: Bool { ply == nil }

    public func shown(in count: Int) -> Int { min(ply ?? count, count) }

    public func hasMovedOn(count: Int) -> Bool { ply != nil && count > seen }

    public mutating func show(_ target: Int, count: Int) {
        let clamped = min(max(target, 0), count)
        guard clamped < count else { return goLive(count: count) }
        if ply == nil { seen = count }
        ply = clamped
    }

    public mutating func back(count: Int) { show(shown(in: count) - 1, count: count) }
    public mutating func forward(count: Int) { show(shown(in: count) + 1, count: count) }
    public mutating func toStart(count: Int) { show(0, count: count) }

    public mutating func goLive(count: Int) {
        ply = nil
        seen = count
    }

    /// An arriving move leaves the board where it is, but a takeback that removes the move shown goes live.
    public mutating func gameChanged(count: Int) {
        guard let ply else { return seen = count }
        if ply >= count { goLive(count: count) } else { seen = min(seen, count) }
    }

    /// No move is ever made from an earlier position: a touch there goes live and is spent. Returns whether the
    /// touch may go on to move the piece.
    public mutating func press(count: Int) -> Bool {
        guard ply != nil else { return true }
        goLive(count: count)
        return false
    }
}
