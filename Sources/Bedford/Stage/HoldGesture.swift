import Foundation

/// What cannot be undone takes a held press (spec/04 "Offers and endings"). The gesture completes when the hold has run
/// its whole length, whether the timer or the release notices first, and never earlier.
@MainActor
public final class HoldGesture {
    public typealias Cancel = @MainActor () -> Void

    public let duration: TimeInterval
    public private(set) var startedAt: Double?
    public private(set) var completions = 0
    public var onComplete: (@MainActor () -> Void)?
    public var onBegin: (@MainActor () -> Void)?
    public var onCancel: (@MainActor () -> Void)?

    private let now: @MainActor () -> Double
    private let schedule: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Cancel
    private var cancelTimer: Cancel?

    public init(
        duration: TimeInterval,
        now: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime },
        schedule: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Cancel = HoldGesture.systemTimer
    ) {
        self.duration = duration
        self.now = now
        self.schedule = schedule
    }

    public var isHolding: Bool { startedAt != nil }

    public func progress() -> Double {
        guard let startedAt else { return 0 }
        return min(1, max(0, (now() - startedAt) / duration))
    }

    public func begin() {
        guard startedAt == nil else { return }
        startedAt = now()
        cancelTimer = schedule(duration) { [weak self] in self?.timerFired() }
        onBegin?()
    }

    /// The press ended. It completes only if the whole hold has passed.
    public func end() {
        guard startedAt != nil else { return }
        if progress() >= 1 { complete() } else { cancel() }
    }

    public func cancel() {
        guard startedAt != nil else { return }
        reset()
        onCancel?()
    }

    private func timerFired() {
        guard let startedAt else { return }
        if progress() >= 1 {
            complete()
        } else {
            // Timers can fire a hair before the clock the gesture reads, so wait out what is left.
            let left = max(0.001, duration - (now() - startedAt))
            cancelTimer = schedule(left) { [weak self] in self?.timerFired() }
        }
    }

    private func complete() {
        reset()
        completions += 1
        onComplete?()
    }

    private func reset() {
        cancelTimer?()
        cancelTimer = nil
        startedAt = nil
    }

    public static let systemTimer: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Cancel = { delay, run in
        let item = DispatchWorkItem { MainActor.assumeIsolated { run() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }
}
