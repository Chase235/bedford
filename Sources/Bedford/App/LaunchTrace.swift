import Darwin
import Foundation

/// Timestamps for the steps of launch, printed by `--launch-trace`. It only records when asked, so a plain launch
/// pays one comparison per mark.
@MainActor
enum LaunchTrace {
    static var isOn = false
    /// Loads the library before the first frame, as launch did before it was moved, to measure the difference.
    static var eager = false
    private static var marks: [(name: String, at: ContinuousClock.Instant)] = []
    private static var processStarted: Date?

    static func begin() {
        processStarted = startTime()
        mark("launcher entered")
    }

    static func mark(_ name: String) {
        guard isOn else { return }
        marks.append((name, .now))
    }

    /// Each step with its time since the launcher was entered and the time it took after the step before.
    static func report() -> String {
        guard let first = marks.first else { return "" }
        var lines: [String] = []
        if let processStarted {
            let before = Date().timeIntervalSince(processStarted) - first.at.duration(to: .now).seconds
            lines.append(String(format: "process start to launcher entered: %.0f ms", max(0, before) * 1000))
        }
        var previous = first.at
        for entry in marks {
            let total = first.at.duration(to: entry.at).seconds * 1000
            let step = previous.duration(to: entry.at).seconds * 1000
            lines.append(String(format: "%8.1f ms  (+%6.1f)  %@", total, step, entry.name))
            previous = entry.at
        }
        return lines.joined(separator: "\n")
    }

    private static func startTime() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let t = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000)
    }
}

extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
