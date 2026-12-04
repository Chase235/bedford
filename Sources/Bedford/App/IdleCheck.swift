import AppKit
import Darwin
import Foundation

/// Shows the window with a correspondence game open, lets it settle, then watches one quiet minute against spec/08 "Budgets".
@MainActor
enum IdleCheck {
    static let settle = 5.0
    static let window = 60.0

    private struct Usage {
        var cpuSeconds: Double
        var wakeups: UInt64
        var footprint: UInt64
    }

    static func run(shell: StageWindow) async -> Int32 {
        let model = shell.stage.model
        guard await model.openGame(id: "dm1lowtm"), await Snapshot.settle({ model.play != nil }) else {
            print("The correspondence game did not open.")
            return 1
        }
        model.setWindowVisible(shell.window.isVisible)
        shell.stage.sync()
        shell.stage.displayIfNeeded()
        let toFrame = LaunchClock.firstFrame.map { LaunchClock.start.duration(to: $0) }
        let toWindow = LaunchClock.windowShown.map { LaunchClock.start.duration(to: $0) }
        print("Game open. Waiting \(Int(settle)) seconds with no input.")
        try? await Task.sleep(for: .seconds(settle))

        let board = shell.stage.boardView
        let wakes = LoopCounter()
        let before = (stepped: board.framesStepped, starts: board.displayLinkStarts, arms: shell.stage.clockTimerArms)
        let usage = read()
        try? await Task.sleep(for: .seconds(window))
        let after = read()
        wakes.stop()

        let cpu = after.cpuSeconds - usage.cpuSeconds
        let perMinute = Double(after.wakeups - usage.wakeups) * 60 / window
        var lines: [String] = []
        lines.append("Idle check, \(Int(window)) seconds after \(Int(settle)) seconds of rest, correspondence game open, demo account.")
        lines.append("Frames the board stepped: \(board.framesStepped - before.stepped)")
        lines.append("Display link running at the end: \(board.displayLinkIsRunning ? "yes" : "no")")
        lines.append("Display link starts in the window: \(board.displayLinkStarts - before.starts)")
        lines.append("Run loop turns on the main thread: \(wakes.turns)")
        lines.append("Timers held by the app: list read \(model.isListTimerRunning ? "armed (5 minutes)" : "not armed"), "
            + "clock tick armed \(shell.stage.clockTimerArms - before.arms) times in the window, "
            + "clock tick pending \(shell.stage.hasClockTimer ? "yes" : "no")")
        let watchdog = model.client.livenessTimerIsArmed ? 1 : 0
        let schedules = (model.isListTimerRunning ? 1 : 0) + (shell.stage.hasClockTimer ? 1 : 0) + watchdog
        lines.append("Repeating schedules held: \(schedules) of the budget of 3 (list read \(model.isListTimerRunning ? "1" : "0"), "
            + "correspondence clock tick \(shell.stage.hasClockTimer ? "1" : "0"), stream silence watchdog \(watchdog), "
            + "real-time clock tick 0). The watchdog is one timer for every open stream. "
            + "The list read wakes once every 5 minutes, so it falls outside a 60 second window.")
        lines.append("Window visible: \(shell.window.isVisible ? "yes" : "no")")
        func ms(_ d: Duration) -> String { String(format: "%.0f ms", d.seconds * 1000) }
        if let toWindow { lines.append("Launch to the window shown: \(ms(toWindow))") }
        if let toFrame { lines.append("Launch to the first drawn frame, demo: \(ms(toFrame)) (budget 400 ms)") }
        lines.append(String(format: "CPU time in the window: %.4f s (%.3f percent of one core)", cpu, cpu / window * 100))
        lines.append("Wakeups in the window: \(after.wakeups - usage.wakeups) (\(String(format: "%.1f", perMinute)) a minute)")
        lines.append(String(format: "Footprint: %.1f MB", Double(after.footprint) / 1_048_576))
        lines.append("Budgets: CPU under 0.1 percent, frames 0 apart from a clock figure that changes, wakeups under 50 a minute, footprint under 150 MB.")
        print(lines.joined(separator: "\n"))
        return 0
    }

    private static func read() -> Usage {
        var info = rusage_info_current()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0)
            }
        }
        guard status == 0 else { return Usage(cpuSeconds: 0, wakeups: 0, footprint: 0) }
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        let seconds = ticks * Double(base.numer) / Double(base.denom) / 1_000_000_000
        return Usage(
            cpuSeconds: seconds, wakeups: info.ri_pkg_idle_wkups + info.ri_interrupt_wkups, footprint: info.ri_phys_footprint)
    }
}

/// Counts the main run loop's turns, which is the most a still window can be asked for.
@MainActor
private final class LoopCounter {
    private(set) var turns = 0
    private var observer: CFRunLoopObserver?

    init() {
        let box = Unmanaged.passUnretained(self)
        var context = CFRunLoopObserverContext(version: 0, info: box.toOpaque(), retain: nil, release: nil, copyDescription: nil)
        observer = CFRunLoopObserverCreate(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0, { _, _, info in
            guard let info else { return }
            let counter = Unmanaged<LoopCounter>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { counter.turns += 1 }
        }, &context)
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func stop() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
    }
}
