import Review

/// Holds first-try success in a band by moving how far below the player's strength steps are served.
/// The research's controller: start 250 below (about 80 percent), and after each block of five
/// first tries move the offset by 50, harder above the band and easier below it.
public struct DifficultyControl: Sendable, Hashable, Codable {
    public static let start = 250.0
    public static let step = 50.0
    public static let block = 5
    public static let band = 0.70...0.85
    static let range = -200.0...600.0

    public private(set) var offset = start
    private var blockResults: [Bool] = []
    public private(set) var firstTries = 0
    public private(set) var firstTryWins = 0

    public init() {}

    public var successShare: Double? { firstTries == 0 ? nil : Double(firstTryWins) / Double(firstTries) }

    public mutating func record(firstTryWon won: Bool) {
        firstTries += 1
        firstTryWins += won ? 1 : 0
        blockResults.append(won)
        guard blockResults.count == Self.block else { return }
        let share = Double(blockResults.filter { $0 }.count) / Double(Self.block)
        if share > Self.band.upperBound {
            offset -= Self.step
        } else if share < Self.band.lowerBound {
            offset += Self.step
        }
        offset = min(max(offset, Self.range.lowerBound), Self.range.upperBound)
        blockResults = []
    }
}

/// Themes that look alike on the board. Served side by side, they teach the difference.
/// Starter pairs from the Lichess theme list; the ideas map replaces this table when it exists.
public enum Confusable {
    static let pairs: [(String, String)] = [
        ("pin", "skewer"),
        ("deflection", "attraction"),
        ("discoveredAttack", "doubleCheck"),
        ("interference", "clearance"),
        ("backRankMate", "smotheredMate"),
        ("hangingPiece", "trappedPiece"),
    ]

    public static func partners(of theme: String) -> [String] {
        pairs.compactMap { $0.0 == theme ? $0.1 : $0.1 == theme ? $0.0 : nil }
    }

    /// Orders themes so each confusable pair sits together, keeping the first appearance order.
    public static func interleaved(_ themes: [String]) -> [String] {
        var out: [String] = []
        for theme in themes where !out.contains(theme) {
            out.append(theme)
            for partner in partners(of: theme) where themes.contains(partner) && !out.contains(partner) {
                out.append(partner)
            }
        }
        return out
    }
}

/// Chooses the next puzzle for a practice run over one or more themes.
public struct PracticePicker: Sendable {
    public let entries: [PuzzleSet.Entry]

    public init(entries: [PuzzleSet.Entry]) {
        self.entries = entries
    }

    /// The rating a step should be served at for this theme.
    public static func target(theme: String, tracker: SkillTracker, global: PuzzleRating, control: DifficultyControl) -> Double {
        tracker.strength(of: theme, global: global) - control.offset
    }

    /// Lichess's search window around a target, half-width `100 + |1500 - rating| / 4`.
    public static func window(around rating: Double) -> Double {
        100 + abs(1500 - rating) / 4
    }

    /// An unseen puzzle carrying `theme` inside the window around `target`, the window widened up to
    /// four times when nothing fits. Closest to the target wins. Failing all four, the closest unseen
    /// puzzle with the theme; failing that, nil.
    public func next(theme: String, target: Double, seen: Set<String>) -> PuzzleSet.Entry? {
        let pool = entries.filter { !seen.contains($0.id) && $0.themeList.contains(theme) }
        func distance(_ e: PuzzleSet.Entry) -> Double { abs(Double(e.rating) - target) }
        let half = Self.window(around: target)
        for widen in 1...4 {
            let fit = pool.filter { distance($0) <= half * Double(widen) }
            if let best = fit.min(by: { distance($0) == distance($1) ? $0.id < $1.id : distance($0) < distance($1) }) {
                return best
            }
        }
        return pool.min { distance($0) == distance($1) ? $0.id < $1.id : distance($0) < distance($1) }
    }

    /// The theme for step `index` of a run over `themes`, with confusable themes taking turns.
    public static func theme(forStep index: Int, of themes: [String]) -> String? {
        let order = Confusable.interleaved(themes)
        return order.isEmpty ? nil : order[index % order.count]
    }
}
