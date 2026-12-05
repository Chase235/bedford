import AppKit
import Testing

@testable import BedfordApp

/// Kevin's crash in 0.2.4 (5 December 2026): New game under the empty overview stopped the app, every time. The
/// message's buttons were appended on each redraw and never cleared, so a press found an old entry whose place ran
/// past the button layers.
@MainActor
@Suite("The empty overview's buttons")
struct OverviewMessageTests {
    @Test("Each redraw of the message lists its buttons once")
    func buttonsListedOnce() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        harness.model.railView = .games
        let panel = OverviewPanel(model: harness.model)
        panel.place(in: CGRect(x: 0, y: 0, width: 900, height: 700))
        panel.layoutSubtreeIfNeeded()
        panel.refresh()
        let first = panel.messageActions.map(\.action)
        #expect(!first.isEmpty)
        panel.apply()
        panel.apply()
        panel.place(in: CGRect(x: 0, y: 0, width: 700, height: 600))
        panel.layoutSubtreeIfNeeded()
        panel.refresh()
        #expect(panel.messageActions.map(\.action) == first)
    }

    @Test("A press on a button the panel has no layer for does nothing")
    func pressOutOfRange() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        let panel = OverviewPanel(model: harness.model)
        panel.place(in: CGRect(x: 0, y: 0, width: 900, height: 700))
        panel.layoutSubtreeIfNeeded()
        panel.refresh()
        panel.pressAction(at: panel.messageActions.count + 3)
        #expect(panel.pressedAction == nil)
    }
}
