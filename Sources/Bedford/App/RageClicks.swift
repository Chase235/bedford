import AppKit
import Telemetry

/// Watches every click for three or more in one spot within a second, the mark of a control that did not answer, and
/// sends one event per burst naming the kind of view under the pointer. Mac apps get no session replay from PostHog,
/// so this is the nearest stand-in.
@MainActor
enum RageClicks {
    private static var clicks: [(time: TimeInterval, point: CGPoint)] = []
    private static var reported = false
    private static var monitor: Any?

    static func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated { note(event) }
            return event
        }
    }

    static func note(_ event: NSEvent) {
        let point = event.locationInWindow
        let time = event.timestamp
        clicks = clicks.filter { time - $0.time < 1 && hypot($0.point.x - point.x, $0.point.y - point.y) < 24 }
        if clicks.isEmpty { reported = false }
        clicks.append((time, point))
        guard clicks.count >= 3, !reported else { return }
        reported = true
        let view = event.window?.contentView?.hitTest(point).map { String(describing: type(of: $0)) } ?? "none"
        Telemetry.capture(.rageClick(view: view))
    }
}
