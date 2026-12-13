import Review

/// How much one result moves a theme estimate, by the theme the step was served under.
/// Lichess's puzzle weights (lila PuzzleFinisher, `ponder`), read as parameters: a step that
/// names its idea proves little, so it counts for little.
public enum StepWeight {
    public static let mix = "mix"

    static let nonHinting: Set<String> = [
        "opening", "middlegame", "endgame", "rookEndgame", "bishopEndgame", "pawnEndgame",
        "knightEndgame", "queenEndgame", "queenRookEndgame", "master", "masterVsMaster", "superGM",
    ]
    static let obvious: Set<String> = ["enPassant", "attackingF2F7", "doubleCheck", "mateIn1", "castling"]

    /// `servedAs` is the theme the step named to the player, or `mix` when it named none.
    public static func of(servedAs theme: String, won: Bool, puzzleDeviation: Double) -> Double {
        let base: Double
        if theme == mix {
            base = 1
        } else if obvious.contains(theme) || theme.hasSuffix("Mate") {
            base = won ? 0.1 : 0.4
        } else if !nonHinting.contains(theme) {
            base = won ? 0.2 : 0.7
        } else {
            base = won ? 0.7 : 0.8
        }
        let unsurePuzzle = puzzleDeviation >= PuzzleRating.provisionalDeviation ? (won ? -0.2 : -0.7) : 0
        return max(base + unsurePuzzle, 0.1)
    }
}

/// One theme's private estimate and the evidence behind it.
public struct ThemeRecord: Sendable, Hashable, Codable {
    public var rating: PuzzleRating
    public var attempts = 0
    public var firstTryWins = 0
    var puzzleRatingTotal = 0.0

    public var failures: Int { attempts - firstTryWins }

    /// Lichess's dashboard figure: average puzzle rating, less 500, plus 1000 times the first-try share.
    public var performance: Double? {
        guard attempts > 0 else { return nil }
        return puzzleRatingTotal / Double(attempts) - 500 + 1000 * Double(firstTryWins) / Double(attempts)
    }

    /// Enough evidence to describe the theme to the player: 6 attempts, 2 first-try wins, 2 failures.
    public var isResolved: Bool { attempts >= 6 && firstTryWins >= 2 && failures >= 2 }
}

/// A Glicko-2 estimate for each puzzle theme, used to pick steps and draw the journey map.
/// The estimates are never shown as numbers, and nothing here writes the visible puzzle rating.
public struct SkillTracker: Sendable, Hashable, Codable {
    /// Attempts at which a theme's own estimate and the global rating weigh the same.
    public static let pull = 20.0

    public private(set) var themes: [String: ThemeRecord] = [:]

    public init() {}

    /// Takes one first-try result. Every theme the puzzle carries moves, weighted by the theme
    /// the step was served under. A theme seen for the first time starts at the global rating.
    public mutating func record(
        puzzleThemes: [String], servedAs: String, puzzleRating: Double, puzzleDeviation: Double,
        won: Bool, global: PuzzleRating
    ) {
        let weight = StepWeight.of(servedAs: servedAs, won: won, puzzleDeviation: puzzleDeviation)
        for theme in Set(puzzleThemes) {
            var record = themes[theme] ?? ThemeRecord(rating: PuzzleRating(
                rating: global.rating, deviation: min(global.deviation, 350), volatility: global.volatility))
            let full = record.rating.after(puzzleRating: puzzleRating, puzzleDeviation: puzzleDeviation, won: won)
            record.rating = Self.blend(record.rating, full, weight)
            record.attempts += 1
            record.firstTryWins += won ? 1 : 0
            record.puzzleRatingTotal += puzzleRating
            themes[theme] = record
        }
    }

    /// The theme's strength, pulled toward the global rating while it holds few attempts:
    /// at 8 attempts it sits mostly at the global figure, at 80 mostly at its own.
    public func strength(of theme: String, global: PuzzleRating) -> Double {
        guard let record = themes[theme] else { return global.rating }
        let n = Double(record.attempts)
        return (n * record.rating.rating + Self.pull * global.rating) / (n + Self.pull)
    }

    /// Themes worth a journey's attention, by Lichess's dashboard rule: more than 1 in 40 of all
    /// attempts, at least 3 failures, and a performance below the global rating. Weakest first.
    public func weakThemes(global: PuzzleRating) -> [String] {
        let total = themes.values.reduce(0) { $0 + $1.attempts }
        return themes
            .filter { _, r in
                Double(r.attempts) * 40 > Double(total) && r.failures >= 3 && (r.performance ?? .infinity) < global.rating
            }
            .sorted { ($0.value.performance ?? 0) < ($1.value.performance ?? 0) }
            .map(\.key)
    }

    /// Lichess's partial update: each field moves the given share of the way to the full update.
    static func blend(_ old: PuzzleRating, _ new: PuzzleRating, _ share: Double) -> PuzzleRating {
        PuzzleRating(
            rating: old.rating + share * (new.rating - old.rating),
            deviation: old.deviation + share * (new.deviation - old.deviation),
            volatility: old.volatility + share * (new.volatility - old.volatility))
    }
}
