import Foundation
import Testing

@testable import BedfordApp

@MainActor
@Suite("Wakeups of a signed-in session at rest")
struct WakeupTests {
    @Test("With the streams open and a game showing, one minute costs few wakeups and the watchdogs share one timer")
    func aMinuteAtRest() async {
        let harness = Harness.make(populated: true)
        let model = harness.model
        await model.start()
        model.setWindowVisible(true)
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play != nil })
        await settle()
        #expect(model.client.livenessTimerIsArmed)
        let held = harness.clock.pendingDeadlines.count
        // The list timer, the one watchdog timer, the demo's one keep-alive tick, and the clock tick at most.
        #expect(held <= 5, "\(held) sleeps pending")
        let before = harness.clock.wakes
        for _ in 0..<60 {
            harness.clock.advance(by: .seconds(1))
            await settle()
        }
        let wakes = harness.clock.wakes - before
        #expect(wakes <= 20, "\(wakes) timer wakes in one minute")
    }
}
