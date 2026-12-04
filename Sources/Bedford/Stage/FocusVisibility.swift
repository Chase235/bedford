import AppKit

/// Focus rings show once a key has moved the focus and hide again at the next click, the way the web's
/// `:focus-visible` behaves. VoiceOver draws its own cursor and needs neither.
@MainActor
enum FocusVisibility {
    private(set) static var isVisible = true
    private static var monitor: Any?

    static func set(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        for window in NSApp?.windows ?? [] { refresh(window.contentView) }
    }

    /// Called once at launch. Rings start hidden, a key without Command shows them, and any click hides them.
    static func watch() {
        guard monitor == nil else { return }
        isVisible = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            let keyed = event.type == .keyDown && !event.modifierFlags.contains(.command)
            let clicked = event.type != .keyDown
            MainActor.assumeIsolated {
                if keyed { set(true) } else if clicked { set(false) }
            }
            return event
        }
    }

    private static func refresh(_ view: NSView?) {
        guard let view else { return }
        (view as? FocusRingHost)?.focusVisibilityChanged()
        view.needsDisplay = true
        view.subviews.forEach(refresh)
    }
}

/// A view that keeps its ring in a layer, so a change in visibility has to redraw it.
@MainActor
protocol FocusRingHost: AnyObject {
    func focusVisibilityChanged()
}
