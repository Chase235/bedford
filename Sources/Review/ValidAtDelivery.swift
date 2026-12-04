import FairPlay

/// Passes an evaluation on only while its permit is still valid at the moment the reader takes it, so a value
/// buffered before the permit ended is never shown after.
enum ValidAtDelivery {
    private final class State: @unchecked Sendable {
        var iterator: AsyncThrowingStream<Evaluation, Error>.Iterator?

        init(_ iterator: AsyncThrowingStream<Evaluation, Error>.Iterator) {
            self.iterator = iterator
        }
    }

    static func wrap(
        _ raw: AsyncThrowingStream<Evaluation, Error>, permit: EvaluationPermit
    ) -> AsyncThrowingStream<Evaluation, Error> {
        let state = State(raw.makeAsyncIterator())
        return AsyncThrowingStream<Evaluation, Error> {
            guard var iterator = state.iterator else { return nil }
            state.iterator = nil
            guard let next = try await iterator.next() else { return nil }
            guard permit.isValid else { throw EvaluationError.permitEnded }
            state.iterator = iterator
            return next
        }
    }
}
