import AppKit
import Design
import Foundation
import Review
import Testing

@testable import BedfordApp

/// A throwaway harness: the rail and the overview drawn offscreen over the demo model, written as PNG for reading.
@MainActor
@Suite("Rail and overview stills")
struct RailStillsTests {
    static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("prototype/out/app")

    /// The rail's slot at each display: the window's content less the inset, as the grid rule gives it.
    static let rails: [(name: String, size: CGSize)] = [
        ("1512", CGSize(width: 218, height: 924)), ("1920", CGSize(width: 277, height: 1060)),
    ]

    static let modules: [(name: String, side: CGFloat)] = [("801", 801), ("936", 936)]

    private func started(
        populated: Bool = true, fillers: Int = 0, signedIn: Bool = true, watch: Bool = false
    ) async -> Harness {
        let harness = Harness.make(populated: populated, fillers: fillers, signedIn: signedIn)
        await harness.model.start()
        if populated && signedIn { _ = await eventually { harness.model.rows.contains { $0.kind == .challenge } } }
        if watch { harness.model.railView = .watch }
        return harness
    }

    private func write(_ image: CGImage?, _ name: String) throws {
        let image = try #require(image)
        #expect(image.width > 0)
        try RailStill.png(image, to: Self.out.appendingPathComponent(name + ".png"))
    }

    private func rail(_ harness: Harness, _ label: String, appearance: Design.Appearance = .graphite, prepare: (RailPanel) -> Void = { _ in }) throws {
        for entry in Self.rails {
            let panel = RailPanel(model: harness.model)
            prepare(panel)
            try write(
                panel.still(size: entry.size, scale: 2, appearance: appearance),
                "rail-\(entry.name)-\(label)-\(appearance == .graphite ? "graphite" : "day")")
        }
    }

    private func overview(_ harness: Harness, _ label: String, appearance: Design.Appearance = .graphite) throws {
        for entry in Self.modules {
            let panel = OverviewPanel(model: harness.model)
            try write(
                panel.still(size: CGSize(width: entry.side, height: entry.side), scale: 2, appearance: appearance),
                "overview-\(entry.name)-\(label)-\(appearance == .graphite ? "graphite" : "day")")
        }
    }

    @Test("Eight games")
    func eight() async throws {
        let harness = await started()
        try rail(harness, "eight")
        try overview(harness, "eight")
    }

    @Test("Eight games in Day")
    func day() async throws {
        let harness = await started()
        try rail(harness, "eight", appearance: .day)
        try overview(harness, "eight", appearance: .day)
    }

    @Test("Fifty games")
    func fifty() async throws {
        let harness = await started(fillers: 42)
        try rail(harness, "fifty")
        try overview(harness, "fifty")
    }

    @Test("No games in progress")
    func none() async throws {
        let harness = await started(populated: false)
        try rail(harness, "none")
        try overview(harness, "none")
    }

    @Test("Signed out")
    func signedOut() async throws {
        let harness = await started(signedIn: false)
        try rail(harness, "signedout")
        try overview(harness, "signedout")
    }

    @Test("Watch")
    func watch() async throws {
        let harness = await started(watch: true)
        try rail(harness, "watch")
        try overview(harness, "watch")
    }

    @Test("Watch over the whole bundled library")
    func watchLibrary() async throws {
        let made = AppModel.makeDemo()
        await made.model.start()
        _ = await eventually { !made.model.library.isEmpty }
        made.model.railView = .watch
        let harness = Harness(
            model: made.model, transport: made.transport, lock: made.lock, clock: TestClock(), origin: ContinuousClock.now)
        try rail(harness, "library")
        try overview(harness, "library")
        try overview(harness, "library", appearance: .day)
    }

    @Test("The list is stale and the pointer and the keys are on rows")
    func staleHoverFocus() async throws {
        let harness = await started()
        harness.clock.advance(by: .seconds(60 * 12))
        try rail(harness, "stale-hover-focus") { panel in
            panel.refresh()
            panel.pointerEntered(.row("dm2danve"))
            panel.hasKeyboardFocus = true
            panel.handle(.down)
            panel.handle(.down)
        }
    }
}
