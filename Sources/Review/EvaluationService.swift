import FairPlay
import Foundation
import Rules

/// Asks the cloud first and the local engine when the cloud has nothing or cannot be reached.
public struct EvaluationService: Sendable {
    private let cloud: CloudEvaluator
    private let engine: Engine

    public init(cloud: CloudEvaluator, engine: Engine) {
        self.cloud = cloud
        self.engine = engine
    }

    /// A cloud answer arrives once and ends the stream. Otherwise the engine's evaluations follow until the
    /// caller stops reading or the permit ends. A cloud answer does not stop an engine search that an earlier
    /// call started: that search ends when its own reader leaves, a newer engine call replaces it, or its permit ends.
    public func evaluate(_ permit: EvaluationPermit, lines: Int = 1) -> AsyncThrowingStream<Evaluation, Error> {
        let cloud = self.cloud, engine = self.engine
        let (raw, continuation) = AsyncThrowingStream.makeStream(of: Evaluation.self, throwing: Error.self)
        let task = Task {
            do {
                let answer: Evaluation?
                do {
                    answer = try await cloud.evaluate(permit, lines: lines)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    answer = nil
                }
                if let answer {
                    continuation.yield(answer)
                    continuation.finish()
                    return
                }
                try Task.checkCancellation()
                guard permit.isValid else { throw EvaluationError.permitEnded }
                for try await evaluation in await engine.evaluate(permit, lines: lines) {
                    continuation.yield(evaluation)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return ValidAtDelivery.wrap(raw, permit: permit)
    }
}
