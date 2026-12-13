import Foundation

/// The player's own puzzle rating, by Glicko-2 as Lichess sets it for puzzles: one rating period per solve.
public struct PuzzleRating: Sendable, Hashable, Codable {
    public var rating: Double
    public var deviation: Double
    public var volatility: Double

    public static let start = PuzzleRating(rating: 1500, deviation: 500, volatility: 0.09)

    static let scale = 173.7178
    static let tau = 0.75
    static let deviationRange = 45.0...500.0
    static let maxVolatility = 0.1
    static let minRating = 400.0
    static let maxChange = 700.0
    public static let provisionalDeviation = 110.0

    public init(rating: Double, deviation: Double, volatility: Double) {
        self.rating = rating
        self.deviation = deviation
        self.volatility = volatility
    }

    public var isProvisional: Bool { deviation >= Self.provisionalDeviation }

    /// The whole number, with a question mark while the rating is still unsure.
    public var text: String { String(Int(rating)) + (isProvisional ? "?" : "") }

    /// The rating after one puzzle, held inside Lichess's limits.
    public func after(puzzleRating: Double, puzzleDeviation: Double, won: Bool) -> PuzzleRating {
        let raw = Self.step(self, against: puzzleRating, deviation: puzzleDeviation, score: won ? 1 : 0, periods: 1)
        let moved = min(max(raw.rating, rating - Self.maxChange), rating + Self.maxChange)
        return PuzzleRating(
            rating: max(moved, Self.minRating),
            deviation: min(max(raw.deviation, Self.deviationRange.lowerBound), Self.deviationRange.upperBound),
            volatility: min(raw.volatility, Self.maxVolatility))
    }

    /// Glickman's eight steps for one game, with the volatility found by the Illinois method.
    static func step(
        _ player: PuzzleRating, against opponent: Double, deviation opponentDeviation: Double, score: Double, periods: Double
    ) -> PuzzleRating {
        let mu = (player.rating - 1500) / scale, phi = player.deviation / scale
        let muJ = (opponent - 1500) / scale, phiJ = opponentDeviation / scale
        let g = 1 / (1 + 3 * phiJ * phiJ / (Double.pi * Double.pi)).squareRoot()
        let expected = 1 / (1 + exp(-g * (mu - muJ)))
        let v = 1 / (g * g * expected * (1 - expected))
        let outcome = g * (score - expected)
        let delta = v * outcome
        let a = log(player.volatility * player.volatility)
        func f(_ x: Double) -> Double {
            let ex = exp(x)
            let spread = phi * phi + v + ex
            return ex * (delta * delta - spread) / (2 * spread * spread) - (x - a) / (tau * tau)
        }
        var low = a
        var high: Double
        if delta * delta > phi * phi + v {
            high = log(delta * delta - phi * phi - v)
        } else {
            var k = 1.0
            high = a - k * tau
            while f(high) < 0 {
                k += 1
                high = a - k * tau
            }
        }
        var fLow = f(low), fHigh = f(high)
        var rounds = 0
        while abs(high - low) > 0.000001, rounds < 1000 {
            rounds += 1
            let mid = low + (low - high) * fLow / (fHigh - fLow)
            let fMid = f(mid)
            if fMid * fHigh <= 0 {
                low = high
                fLow = fHigh
            } else {
                fLow /= 2
            }
            high = mid
            fHigh = fMid
        }
        let volatility = exp(low / 2)
        let phiStar = (phi * phi + periods * volatility * volatility).squareRoot()
        let newPhi = 1 / (1 / (phiStar * phiStar) + 1 / v).squareRoot()
        let newMu = mu + newPhi * newPhi * outcome
        return PuzzleRating(rating: newMu * scale + 1500, deviation: newPhi * scale, volatility: volatility)
    }
}

/// What this Mac remembers about the player's puzzles: the rating, and which puzzles already counted.
public struct PuzzleLedger: Sendable, Hashable, Codable {
    public var rating = PuzzleRating.start
    public var played: Set<String> = []

    public init() {}

    /// Takes a puzzle's first result. A puzzle that already counted changes nothing.
    public mutating func record(_ puzzle: Puzzle, won: Bool) {
        guard played.insert(puzzle.id).inserted else { return }
        rating = rating.after(puzzleRating: Double(puzzle.rating), puzzleDeviation: Double(puzzle.deviation), won: won)
    }
}
