import Foundation
import Rules

/// How Lichess grades a move that lost ground.
public enum Judgment: String, Sendable, Hashable, CaseIterable {
    case inaccuracy, mistake, blunder

    /// lila ui/analyse/src/view/roundTraining.ts lines 35 to 37.
    public var mark: String {
        switch self {
        case .inaccuracy: "?!"
        case .mistake: "?"
        case .blunder: "??"
        }
    }

    public var word: String { rawValue }
}

/// Lichess's review numbers, computed as lila computes them. Each constant names its file and line at the pinned
/// commits: lila 92da3a1, scalachess 9172e6c, scalalib 68c51f9.
public enum ReviewNumbers {
    /// scalachess core/src/main/scala/eval.scala line 108.
    static let multiplier = -0.00368208
    /// scalachess core/src/main/scala/eval.scala line 57.
    static let ceiling = 1000
    /// lila modules/tree/src/main/Advice.scala lines 45 to 49.
    static let judgmentDrops: [(drop: Double, judgment: Judgment)] = [(0.3, .blunder), (0.2, .mistake), (0.1, .inaccuracy)]
    /// lila modules/tree/src/main/Advice.scala lines 100 to 101 and 103 to 104.
    static let mateInaccuracyBeyond = 999
    static let mateMistakeBeyond = 700
    /// lila modules/analyse/src/main/AccuracyPercent.scala line 52.
    static let accuracyScale = 103.1668100711649
    static let accuracyDecay = -0.04354415386753951
    static let accuracyOffset = -3.166924740191411
    /// lila modules/analyse/src/main/AccuracyPercent.scala line 53.
    static let uncertaintyBonus = 1.0
    /// lila modules/analyse/src/main/AccuracyPercent.scala line 82.
    static let windowRange = 2...8
    static let windowDivisor = 10
    /// lila modules/analyse/src/main/AccuracyPercent.scala line 87.
    static let weightRange = 0.5...12.0

    /// White's winning chances from -1 to +1. scalachess eval.scala lines 107 to 110.
    public static func winningChances(centipawns: Int) -> Double {
        min(1, max(-1, 2 / (1 + exp(multiplier * Double(centipawns))) - 1))
    }

    /// White's win percent from 0 to 100. A mate counts as the ceiling. scalachess eval.scala lines 95 to 102.
    public static func winPercent(_ score: Score) -> Double {
        let centipawns: Int
        switch score {
        case .centipawns(let value): centipawns = min(ceiling, max(-ceiling, value))
        case .mate(let moves): centipawns = moves > 0 ? ceiling : -ceiling
        }
        return 50 + 50 * winningChances(centipawns: centipawns)
    }

    /// The graph's value: a mate plots level with the ceiling. lila ui/chart/src/acpl.ts lines 70 to 77.
    public static func graphChances(_ score: Score) -> Double {
        winPercent(score) / 50 - 1
    }

    /// One move's accuracy from the mover's win percent before and after. AccuracyPercent.scala lines 46 to 54.
    public static func moveAccuracy(before: Double, after: Double) -> Double {
        if after >= before { return 100 }
        let raw = accuracyScale * exp(accuracyDecay * (before - after)) + accuracyOffset
        return min(100, max(0, raw + uncertaintyBonus))
    }

    /// Each side's accuracy over a game, from the score of every position, the first included.
    /// A mean of the volatility-weighted mean and the harmonic mean. AccuracyPercent.scala lines 79 to 113.
    public static func gameAccuracy(scores: [Score], firstMover: Side) -> (white: Double?, black: Double?) {
        let percents = scores.map(winPercent)
        guard percents.count >= 2 else { return (nil, nil) }
        let window = min(windowRange.upperBound, max(windowRange.lowerBound, (percents.count - 1) / windowDivisor))
        // Line 84 pads the front so every move has a weight.
        var windows = Array(repeating: Array(percents.prefix(window)), count: max(0, min(window, percents.count) - 2))
        for start in 0...max(0, percents.count - window) {
            windows.append(Array(percents[start..<min(percents.count, start + window)]))
        }
        let weights = windows.map { min(weightRange.upperBound, max(weightRange.lowerBound, deviation($0))) }
        var white: [(accuracy: Double, weight: Double)] = [], black = white
        for index in 0..<min(percents.count - 1, weights.count) {
            let before = percents[index], after = percents[index + 1]
            if (index % 2 == 0) == (firstMover == .white) {
                white.append((moveAccuracy(before: before, after: after), weights[index]))
            } else {
                black.append((moveAccuracy(before: 100 - before, after: 100 - after), weights[index]))
            }
        }
        // Lichess gives both sides a figure or neither (line 113, one value for the pair).
        guard let first = combined(white), let second = combined(black) else { return (nil, nil) }
        return (first, second)
    }

    private static func combined(_ moves: [(accuracy: Double, weight: Double)]) -> Double? {
        let total = moves.reduce(0) { $0 + $1.weight }
        guard !moves.isEmpty, total > 0 else { return nil }
        let weighted = moves.reduce(0) { $0 + $1.accuracy * $1.weight } / total
        // scalalib lila/src/main/scala/Maths.scala line 24 floors each value at 1.
        let harmonic = Double(moves.count) / moves.reduce(0) { $0 + 1 / max(1, $1.accuracy) }
        return (weighted + harmonic) / 2
    }

    /// Population deviation, as scalalib Maths.scala lines 63 to 68.
    private static func deviation(_ values: [Double]) -> Double {
        let mean = values.reduce(0, +) / Double(values.count)
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
    }

    /// The grade of one move, or nil. `playedEngineChoice` is the gate in lila modules/tree/src/main/Analysis.scala
    /// line 53: a move that was the engine's own first choice is never marked.
    public static func judgment(before: Score, after: Score, mover: Side, playedEngineChoice: Bool) -> Judgment? {
        if playedEngineChoice { return nil }
        let sign = mover == .white ? 1 : -1
        switch (before, after) {
        case (.centipawns(let was), .centipawns(let now)):
            // Advice.scala lines 55 to 58 read the raw score, with no ceiling.
            let lost = Double(sign) * (winningChances(centipawns: was) - winningChances(centipawns: now))
            return judgmentDrops.first { $0.drop <= lost }?.judgment
        case (.centipawns(let was), .mate(let moves)) where moves * sign < 0:
            // Mate created, Advice.scala lines 78 and 100 to 102.
            let own = was * sign
            return own < -mateInaccuracyBeyond ? .inaccuracy : own < -mateMistakeBeyond ? .mistake : .blunder
        case (.mate(let moves), .centipawns(let now)) where moves * sign > 0:
            // Mate lost, Advice.scala lines 80 and 103 to 105.
            let own = now * sign
            return own > mateInaccuracyBeyond ? .inaccuracy : own > mateMistakeBeyond ? .mistake : .blunder
        case (.mate(let was), .mate(let now)) where was * sign > 0 && now * sign < 0:
            return .blunder
        default:
            return nil
        }
    }
}

/// A whole game's review: the score of every position, each side's accuracy, and the moves that are marked.
public struct GameAnalysis: Sendable, Hashable {
    /// One score per position, the first included, from White's side.
    public let scores: [Score]
    /// Keyed by ply: the move that reached position `ply`.
    public let judgments: [Int: Judgment]
    public let whiteAccuracy: Int?
    public let blackAccuracy: Int?

    /// `engineChoices[i]` is the engine's first move in position `i`, and `played[i]` the move the game made there.
    public init(scores: [Score], engineChoices: [Move?], played: [Move], firstMover: Side) {
        self.scores = scores
        var found: [Int: Judgment] = [:]
        for index in 0..<max(0, min(scores.count - 1, played.count)) {
            let mover = (index % 2 == 0) ? firstMover : firstMover.opposite
            let choice = index < engineChoices.count ? engineChoices[index] : nil
            found[index + 1] = ReviewNumbers.judgment(
                before: scores[index], after: scores[index + 1], mover: mover, playedEngineChoice: choice == played[index])
        }
        judgments = found
        let accuracy = ReviewNumbers.gameAccuracy(scores: scores, firstMover: firstMover)
        // scalalib model/src/main/scala/model.scala line 42 rounds to the closest whole number.
        whiteAccuracy = accuracy.white.map { Int($0.rounded()) }
        blackAccuracy = accuracy.black.map { Int($0.rounded()) }
    }

    public var markedPlies: [Int] { judgments.keys.sorted() }

    public func nextMarked(after ply: Int) -> Int? { markedPlies.first { $0 > ply } }

    public func previousMarked(before ply: Int) -> Int? { markedPlies.last { $0 < ply } }

    /// The score of a position the game ended on, which no engine is asked about. A stalemate is level.
    public static func finalScore(of position: Position) -> Score? {
        guard position.legalMoves().isEmpty else { return nil }
        guard position.isCheckmate else { return .centipawns(0) }
        return .mate(position.sideToMove == .white ? -1 : 1)
    }
}
