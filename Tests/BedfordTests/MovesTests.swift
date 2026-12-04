import AppKit
import Design
import Foundation
import QuartzCore
import Testing

@testable import BedfordApp

private func press(_ code: UInt16) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
}

private func animationKeys(in layer: CALayer) -> [String] {
    var found = layer.animationKeys() ?? []
    for child in layer.sublayers ?? [] { found += animationKeys(in: child) }
    return found
}

@MainActor
@Suite("Moves, the height rule")
struct MovesHeightTests {
    private func content(_ choice: MovesChoice) async -> RailContent {
        let harness = Harness.make()
        await harness.model.start()
        #expect(await harness.model.openGame(id: "dm1lowtm"))
        var content = RailBuilder.content(harness.model, now: harness.model.clock.now())
        content.moves = choice
        return content
    }

    @Test("Moves takes 45 percent in whole points, never under 200, and is drawn hidden under a span of 296")
    func rule() {
        #expect(MovesRule.height(span: 682, choice: .shown) == 306)
        #expect(MovesRule.height(span: 818, choice: .shown) == 368)
        #expect(MovesRule.height(span: 437, choice: .shown) == 200)
        #expect(MovesRule.height(span: 296, choice: .shown) == 200)
        #expect(MovesRule.height(span: 295, choice: .shown) == MovesRule.lineHeight)
        #expect(!MovesRule.shows(span: 295, choice: .shown) && MovesRule.shows(span: 296, choice: .shown))
        #expect(MovesRule.height(span: 682, choice: .hidden) == MovesRule.lineHeight)
        #expect(MovesRule.height(span: 682, choice: .absent) == nil)
        #expect(MovesRule.leastSpan - MovesRule.floorHeight == 2 * RailMetrics.rowPitch)
    }

    @Test("The smallest window's sidebar still shows two rows of Active games")
    func smallestWindow() async {
        let rail = StageLayout.make(content: StageLayout.minimumContentSize).rail
        for scale in [1, 2, 3] as [CGFloat] {
            let geometry = RailGeometry(size: rail.size, content: await content(.absent), scale: scale)
            #expect(geometry.clip.height >= 2 * RailMetrics.rowPitch)
        }
    }

    @Test("A notice in the account line takes its room from the list, and Moves keeps its height")
    func notice() async {
        var content = await content(.shown)
        let size = CGSize(width: 218, height: 924)
        let plain = RailGeometry(size: size, content: content)
        content.foot.notes = ["The list is five minutes old. Lichess could not be reached."]
        let noted = RailGeometry(size: size, content: content)
        let grown = noted.account.height - plain.account.height
        #expect(grown > 0)
        #expect(noted.span == plain.span && noted.moves?.height == plain.moves?.height)
        #expect(noted.clip.height == plain.clip.height - grown)
        #expect(noted.moves?.maxY == noted.account.minY)
    }

    @Test("The share comes from the window and never from the number of moves")
    func notFromMoves() async {
        let harness = Harness.make()
        await harness.model.start()
        #expect(await harness.model.openGame(id: "dm1lowtm"))
        let size = CGSize(width: 218, height: 924)
        let before = RailGeometry(size: size, content: RailBuilder.content(harness.model, now: harness.model.clock.now()))
        let move = harness.model.play?.board.position.move(san: "Qd2")
        if let move { await harness.model.place(move) }
        let after = RailGeometry(size: size, content: RailBuilder.content(harness.model, now: harness.model.clock.now()))
        #expect(before.moves == after.moves && before.clip == after.clip)
    }

    @Test("Hidden by choice, only the line is left and the list takes the rest")
    func hiddenChoice() async {
        let shown = RailGeometry(size: CGSize(width: 218, height: 924), content: await content(.shown))
        let hidden = RailGeometry(size: CGSize(width: 218, height: 924), content: await content(.hidden))
        #expect(hidden.moves?.height == MovesRule.lineHeight && hidden.movesBody == nil)
        #expect(hidden.clip.height == shown.clip.height + (shown.moves?.height ?? 0) - MovesRule.lineHeight)
    }

    @Test("With no game open Moves is absent and the list reaches the account line")
    func absent() async {
        let harness = Harness.make()
        await harness.model.start()
        let content = RailBuilder.content(harness.model, now: harness.model.clock.now())
        #expect(content.moves == .absent)
        let geometry = RailGeometry(size: CGSize(width: 218, height: 924), content: content)
        #expect(geometry.moves == nil && geometry.movesLine == nil && geometry.movesBody == nil)
        #expect(geometry.clip.maxY == geometry.account.minY)
    }
}

@MainActor
@Suite("Moves, the line and the choice")
struct MovesLineTests {
    private func rail(size: CGSize = CGSize(width: 1512, height: 944), open id: String? = "dm1lowtm") async -> StageRig {
        await StageRig(size: size, open: id)
    }

    @Test("Hiding and showing is a cut: no layer in the sidebar is animating")
    func cut() async throws {
        let rig = await rail()
        let panel = rig.stage.rail
        for _ in 0..<2 {
            panel.activate(.moves)
            rig.stage.sync()
            panel.layoutSubtreeIfNeeded()
            #expect(animationKeys(in: panel.layer!).isEmpty)
            #expect(panel.record.layer?.animationKeys() == nil)
        }
    }

    @Test("Both choices are kept across launches, and the demo keeps them in memory only")
    func kept() async throws {
        let suite = "bedford.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Harness.make(defaults: defaults).model
        #expect(!first.railIsHidden && !first.recordIsHidden)
        first.toggleRail()
        first.toggleRecord()
        #expect(defaults.bool(forKey: "bedford.sidebarHidden") && defaults.bool(forKey: "bedford.movesHidden"))
        let second = Harness.make(defaults: defaults).model
        #expect(second.railIsHidden && second.recordIsHidden)
        second.toggleRail()
        #expect(!defaults.bool(forKey: "bedford.sidebarHidden") && defaults.bool(forKey: "bedford.movesHidden"))
        let demo = Harness.make().model
        demo.toggleRail()
        #expect(demo.defaults == nil)
        #expect(Harness.make(defaults: defaults).model.railIsHidden == false)
    }

    @Test("Moves is the record's own foot and list: the plan is the one the record drew, and the overview has none")
    func sameThingShown() async throws {
        let rig = await rail()
        let record = rig.stage.record
        record.refresh()
        #expect(record.mode == .play)
        #expect(record.foot.actionTitles == ["Draw", "Takeback", "Resign"])
        #expect(record.list.rows.count == rig.model.play?.moves.count)
        await rig.model.openOverview()
        rig.stage.sync()
        record.refresh()
        #expect(record.mode == .none && record.list.rows.isEmpty)
    }

    @Test("The snapshot script draws the moves-hidden and full-screen states")
    func states() throws {
        #expect(Snapshot.states.contains("moves-hidden") && Snapshot.states.contains("full-screen"))
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/snapshots.sh")
        let text = try String(contentsOf: script, encoding: .utf8)
        #expect(text.contains("moves-hidden") && text.contains("full-screen"))
    }
}
