import Foundation

/// One timer for the silence limit of every open stream, so two streams do not each hold a schedule of their own.
/// It sleeps to the earliest deadline and, on waking, ends any stream that has stayed silent past its limit.
final class LivenessMonitor: @unchecked Sendable {
    private struct Entry {
        var last: Duration
        var limit: Duration
        var waiter: CheckedContinuation<Bool, Never>?
    }

    private let lock = NSLock()
    private var entries: [UInt64: Entry] = [:]
    private var nextID: UInt64 = 0
    private var timer: Task<Void, Never>?
    private var scheduled: Duration?
    private let elapsed: @Sendable () -> Duration
    private let sleep: @Sendable (Duration) async -> Void

    init(_ clock: any Clock<Duration>) {
        (elapsed, sleep) = Self.reading(clock)
    }

    private static func reading<C: Clock<Duration>>(
        _ clock: C
    ) -> (@Sendable () -> Duration, @Sendable (Duration) async -> Void) {
        let start = clock.now
        // Two seconds of leeway lets the system fold this wake into another, and a dead stream is still found by 17 seconds.
        return ({ start.duration(to: clock.now) }, { try? await clock.sleep(for: $0, tolerance: .seconds(2)) })
    }

    var isArmed: Bool { lock.withLock { timer != nil } }

    func register(limit: Duration) -> UInt64 {
        lock.withLock {
            nextID += 1
            entries[nextID] = Entry(last: elapsed(), limit: limit, waiter: nil)
            return nextID
        }
    }

    func touch(_ id: UInt64) {
        let now = elapsed()
        lock.withLock { entries[id]?.last = now }
    }

    func remove(_ id: UInt64) {
        let waiter = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            let waiter = entries.removeValue(forKey: id)?.waiter
            if entries.isEmpty { stopTimer() }
            return waiter
        }
        waiter?.resume(returning: false)
    }

    /// Returns true when the stream stayed silent for its limit, and false when it was removed first.
    func silence(of id: UInt64) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                let refused = lock.withLock { () -> Bool in
                    guard entries[id] != nil else { return true }
                    entries[id]?.waiter = continuation
                    arm()
                    return false
                }
                if refused { continuation.resume(returning: false) }
            }
        } onCancel: {
            remove(id)
        }
    }

    /// Called with the lock held.
    private func arm() {
        guard let next = entries.values.map({ $0.last + $0.limit }).min() else { return }
        if let scheduled, scheduled <= next, timer != nil { return }
        timer?.cancel()
        scheduled = next
        timer = Task { [weak self] in await self?.run() }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
        scheduled = nil
    }

    private func run() async {
        while !Task.isCancelled {
            let step: (wait: Duration, dead: [CheckedContinuation<Bool, Never>])? = lock.withLock {
                let now = elapsed()
                var dead: [CheckedContinuation<Bool, Never>] = []
                for (id, entry) in entries where entry.last + entry.limit <= now {
                    if let waiter = entry.waiter { dead.append(waiter) }
                    entries[id] = nil
                }
                guard let next = entries.values.map({ $0.last + $0.limit }).min() else {
                    stopTimer()
                    return (.zero, dead)
                }
                scheduled = next
                return (next - now, dead)
            }
            guard let step else { return }
            for waiter in step.dead { waiter.resume(returning: true) }
            if step.wait <= .zero { return }
            await sleep(step.wait)
        }
    }
}
