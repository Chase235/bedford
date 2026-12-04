import FairPlay
import Rules

/// A whole-game pass asks about one position at a time, and each question needs that position's own permit.
public enum GamePass {
    /// Deep enough to grade a move, and under a second a position on this Mac (research/review-depth.md section 7).
    public static let depth = 18
}

extension EvaluationService {
    /// One settled answer for a position: the cloud's, or the engine's once it has read `depth` plies deep.
    /// It throws when the permit ends, and nothing it read is returned after that.
    public func settled(_ permit: EvaluationPermit, depth: Int = GamePass.depth) async throws -> Evaluation {
        var last: Evaluation?
        for try await evaluation in evaluate(permit) {
            last = evaluation
            if evaluation.source == .cloud || evaluation.depth >= depth { break }
        }
        try Task.checkCancellation()
        guard let last, permit.isValid else { throw EvaluationError.permitEnded }
        return last
    }
}
