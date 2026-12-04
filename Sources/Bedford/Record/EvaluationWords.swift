import Design
import Foundation
import Review
import Rules

enum EvaluationThresholds {
    /// Under half a pawn the engine's depth moves the number more than the position does, so it reads as even.
    static let evenBelow = 50
    /// Three pawns up is a decided game at club strength, and Lichess's win chance passes three in four there.
    static let winningFrom = 300
    /// Lichess's own curve from centipawns to a win chance, so the band matches what players already read.
    static let winChanceSlope = 0.00368208
}

/// An evaluation as the record shows it: a word, then the number, and how much of the bar belongs to White.
struct EvaluationReading: Equatable {
    var word: String
    var number: String
    var whiteShare: Double

    var line: String { word + ", " + number }

    var spoken: String {
        let reading = number.hasPrefix("+") ? "plus " + number.dropFirst() : number.hasPrefix("-") ? "minus " + number.dropFirst() : number
        return word + ", " + reading
    }

    static func make(_ score: Score) -> EvaluationReading {
        switch score {
        case .mate(let moves):
            let side = moves >= 0 ? "White" : "Black"
            let count = abs(moves)
            return EvaluationReading(
                word: "\(side) is winning", number: (moves >= 0 ? "" : "-") + "M\(count)", whiteShare: moves >= 0 ? 1 : 0)
        case .centipawns(let value):
            let size = abs(value)
            let side = value >= 0 ? "White" : "Black"
            let word: String
            if size < EvaluationThresholds.evenBelow {
                word = "Even"
            } else if size < EvaluationThresholds.winningFrom {
                word = "\(side) is better"
            } else {
                word = "\(side) is winning"
            }
            let pawns = Double(value) / 100
            let number = value == 0 ? "0.00" : String(format: "%+.2f", pawns)
            let share = 0.5 + 0.5 * (2 / (1 + exp(-EvaluationThresholds.winChanceSlope * Double(value))) - 1)
            return EvaluationReading(word: word, number: number, whiteShare: share)
        }
    }

    static func sourceLine(_ evaluation: Evaluation) -> String {
        let source = evaluation.source == .cloud ? "Lichess cloud" : "Engine on this Mac"
        return "\(source), depth \(evaluation.depth)"
    }

    /// Up to three lines as numbered moves, such as "12. Nf3 d5 13. c4", or "12... d5" when Black moves first. A line
    /// never moves a piece.
    static func lines(_ evaluation: Evaluation, from position: Position, plies: Int = 8) -> [String] {
        let single = evaluation.lines.count == 1
        return evaluation.lines.prefix(RecordMetrics.evaluationLineCount).map { line in
            var current = position
            var number = position.fullMoveNumber
            var moves: [String] = []
            for move in line.moves.prefix(plies) {
                guard let next = current.applying(move) else { break }
                let san = current.san(for: move)
                if current.sideToMove == .white {
                    moves.append("\(number). \(san)")
                } else {
                    moves.append(moves.isEmpty ? "\(number)... \(san)" : san)
                    number += 1
                }
                current = next
            }
            // With one line the word above already says the score.
            return single ? moves.joined(separator: " ") : make(line.score).number + "  " + moves.joined(separator: " ")
        }
    }
}
