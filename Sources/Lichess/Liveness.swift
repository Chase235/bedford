import Foundation

/// The waits between reopens: at once, then 1, 2, 4 seconds and so on up to 30. A stream that stayed up for 60 seconds starts over.
public struct ReopenSchedule: Sendable, Equatable {
    public static let ceiling = Duration.seconds(30)
    public static let stableAfter = Duration.seconds(60)

    private var failures = 0

    public init() {}

    public mutating func delayAfterFailure(connectedFor: Duration) -> Duration {
        if connectedFor >= Self.stableAfter { failures = 0 }
        defer { failures += 1 }
        guard failures > 0 else { return .zero }
        return min(.seconds(1 << min(failures - 1, 10)), Self.ceiling)
    }
}

public enum StreamLiveness {
    public static let silenceLimit = Duration.seconds(15)

    /// Passes every line through, keep-alives included. Silence for the whole limit ends the stream with `streamDead`.
    /// Streams that share a monitor share one timer for their limits.
    static func watch(
        _ source: AsyncThrowingStream<String, Error>,
        clock: any Clock<Duration>,
        silenceLimit: Duration,
        monitor: LivenessMonitor?,
        passesKeepAlives: Bool = true
    ) -> AsyncThrowingStream<String, Error> {
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        let monitor = monitor ?? LivenessMonitor(clock)
        let id = monitor.register(limit: silenceLimit)
        let task = Task {
            await run(source, monitor: monitor, id: id, passesKeepAlives: passesKeepAlives, into: continuation)
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public static func watch(
        _ source: AsyncThrowingStream<String, Error>,
        clock: any Clock<Duration>,
        silenceLimit: Duration = StreamLiveness.silenceLimit
    ) -> AsyncThrowingStream<String, Error> {
        watch(source, clock: clock, silenceLimit: silenceLimit, monitor: nil as LivenessMonitor?)
    }

    private enum Outcome: Sendable {
        case ended(Error?)
        case dead
        case stopped
    }

    private static func run(
        _ source: AsyncThrowingStream<String, Error>,
        monitor: LivenessMonitor,
        id: UInt64,
        passesKeepAlives: Bool,
        into continuation: AsyncThrowingStream<String, Error>.Continuation
    ) async {
        let outcome = await withTaskGroup(of: Outcome.self) { group -> Outcome in
            group.addTask {
                do {
                    for try await line in source {
                        monitor.touch(id)
                        // A blank line only proves the stream is alive, and the reader skips it, so it is not
                        // handed on where that would wake another task for nothing.
                        if passesKeepAlives || !line.allSatisfy(\.isWhitespace) { continuation.yield(line) }
                    }
                    return .ended(nil)
                } catch {
                    return .ended(error)
                }
            }
            group.addTask { await monitor.silence(of: id) ? .dead : .stopped }
            let first = await group.next() ?? .stopped
            group.cancelAll()
            return first
        }
        monitor.remove(id)
        switch outcome {
        case .dead: continuation.finish(throwing: LichessError.streamDead)
        case let .ended(error): continuation.finish(throwing: error)
        case .stopped: continuation.finish()
        }
    }

    /// Opens a stream, and opens it again when it ends or dies, on the schedule above. A refusal that retrying cannot mend ends it.
    public static func reopening<T: Sendable>(
        clock: any Clock<Duration>,
        reopenAfterCleanEnd: Bool = true,
        open: @escaping @Sendable () async throws -> AsyncThrowingStream<T, Error>
    ) -> AsyncThrowingStream<T, Error> {
        let (stream, continuation) = AsyncThrowingStream<T, Error>.makeStream()
        let task = Task {
            await loop(clock: clock, reopenAfterCleanEnd: reopenAfterCleanEnd, open: open, into: continuation)
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    static func isFatal(_ error: Error) -> Bool {
        guard let error = error as? LichessError else { return error is CancellationError }
        switch error {
        case .unauthorized, .notSignedIn, .eventStreamAlreadyOpen, .decoding: return true
        case let .http(status, _): return (400..<500).contains(status) && status != 429
        case .rateLimited, .transport, .streamDead: return false
        }
    }

    private static func loop<C: Clock<Duration>, T: Sendable>(
        clock: C,
        reopenAfterCleanEnd: Bool,
        open: @Sendable () async throws -> AsyncThrowingStream<T, Error>,
        into continuation: AsyncThrowingStream<T, Error>.Continuation
    ) async {
        var schedule = ReopenSchedule()
        while !Task.isCancelled {
            let opened = clock.now
            do {
                for try await value in try await open() { continuation.yield(value) }
                if !reopenAfterCleanEnd {
                    continuation.finish()
                    return
                }
            } catch {
                if isFatal(error) {
                    continuation.finish(throwing: error is CancellationError ? nil : error)
                    return
                }
            }
            let delay = schedule.delayAfterFailure(connectedFor: opened.duration(to: clock.now))
            if delay > .zero { try? await clock.sleep(for: delay) }
        }
        continuation.finish()
    }
}
