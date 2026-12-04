import Foundation

/// What the new game form asks before it sends anything. Each answer is a sentence for the form to show, or nil.
public enum NewGameLimits {
    public static let gamesInProgress = 200
    public static let openSeeks = 5
    public static let shortestRealTimeSeconds = 480

    public static func refusal(gamesInProgress count: Int) -> String? {
        count >= gamesInProgress ? "You have 200 games in progress. Lichess allows no more, so finish one first." : nil
    }

    /// Lichess counts each increment second as 40 seconds of play, and the Board API takes only rapid or slower.
    public static func refusal(realTimeMinutes minutes: Double, increment: Int) -> String? {
        let estimate = minutes * 60 + 40 * Double(increment)
        return estimate < Double(shortestRealTimeSeconds)
            ? "Games this fast cannot be played here. Lichess counts the increment as 40 seconds a move, and the total must reach 8 minutes."
            : nil
    }
}

/// Seeks opened in this session. A board token cannot list or cancel them, and a sixth drops the oldest silently.
/// Correspondence seeks count for the session. Real-time seeks count only while held open.
public struct SeekLedger: Sendable, Equatable {
    public private(set) var opened = 0
    public private(set) var realTimeOpen = 0

    public init() {}

    public mutating func recordOpened() {
        opened += 1
    }

    public mutating func recordRealTimeOpened() {
        realTimeOpen += 1
    }

    public mutating func recordRealTimeClosed() {
        realTimeOpen = max(0, realTimeOpen - 1)
    }

    public var total: Int { opened + realTimeOpen }

    public var warning: String? {
        total >= NewGameLimits.openSeeks
            ? "You have opened five seeks. Another will cancel the oldest, and Bedford cannot list or cancel them."
            : nil
    }
}
