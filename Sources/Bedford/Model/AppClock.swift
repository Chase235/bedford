import Foundation

/// The only source of time the model reads, so a test can move it.
public struct AppClock: Sendable {
    public var now: @Sendable () -> ContinuousClock.Instant
    public var sleep: @Sendable (Duration) async throws -> Void
    /// A sleep the system may end late by up to the second value, so the wake can share one with other work.
    public var sleepLoosely: @Sendable (Duration, Duration) async throws -> Void
    /// The calendar date, which picks the month's games in Watch.
    public var date: @Sendable () -> Date = { Date() }

    public init(
        now: @escaping @Sendable () -> ContinuousClock.Instant,
        sleep: @escaping @Sendable (Duration) async throws -> Void,
        sleepLoosely: (@Sendable (Duration, Duration) async throws -> Void)? = nil
    ) {
        self.now = now
        self.sleep = sleep
        self.sleepLoosely = sleepLoosely ?? { duration, _ in try await sleep(duration) }
    }

    public static let system = AppClock(
        now: { .now }, sleep: { try await ContinuousClock().sleep(for: $0) },
        sleepLoosely: { try await ContinuousClock().sleep(for: $0, tolerance: $1) })

    /// Wraps a clock that is not the system's, with `origin` as the instant it started.
    public static func following<C: Clock>(
        _ clock: C, origin: ContinuousClock.Instant
    ) -> AppClock where C.Duration == Duration, C: Sendable {
        let start = clock.now
        return AppClock(
            now: { origin.advanced(by: start.duration(to: clock.now)) },
            sleep: { try await clock.sleep(for: $0) },
            sleepLoosely: { try await clock.sleep(for: $0, tolerance: $1) }
        )
    }
}

/// How times are written in the rail, the strips and the overview.
public enum TimeText {
    /// Real time reads `12:34`, with tenths under ten seconds.
    public static func realTime(_ remaining: Duration) -> String {
        let total = max(0, remaining.components.seconds)
        // Capped, because a time from the wire too large for an Int would stop the app in the conversion.
        let milliseconds = max(0, Int(min(remaining / .milliseconds(1), 1e15)))
        if milliseconds < 10_000 {
            return "\(milliseconds / 1000).\((milliseconds % 1000) / 100)"
        }
        let hours = Int(total) / 3600, minutes = (Int(total) % 3600) / 60, seconds = Int(total) % 60
        if hours > 0 { return "\(hours):" + pad(minutes) + ":" + pad(seconds) }
        return "\(minutes):" + pad(seconds)
    }

    /// Correspondence reads `2d 4h`, then `18h 20m`, then `42m`.
    public static func correspondence(_ remaining: Duration) -> String {
        let total = max(0, Int(remaining.components.seconds))
        let days = total / 86_400, hours = (total % 86_400) / 3600, minutes = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(total)s"
    }

    private static func pad(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }

    /// How long ago, for the rail's foot.
    public static func age(_ elapsed: Duration) -> String {
        let seconds = max(0, Int(elapsed.components.seconds))
        if seconds < 60 { return "just now" }
        let minutes = seconds / 60
        if minutes < 60 { return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago" }
        let hours = minutes / 60
        if hours < 48 { return hours == 1 ? "1 hour ago" : "\(hours) hours ago" }
        return "\(hours / 24) days ago"
    }
}
