import AppKit
import Foundation
import Testing

@testable import BedfordApp

@MainActor
@Suite("The overview's grid", .serialized)
struct RailGridTests {
    private func grid(_ count: Int, _ side: CGFloat) -> OverviewGrid {
        OverviewGrid(count: count, in: CGSize(width: side, height: side))
    }

    @Test("Columns are as many boards of at least 184 points as fit, each a whole number of squares")
    func columns() {
        for side: CGFloat in [396, 801, 936, 1216, 1600] {
            let layout = grid(12, side)
            let inner = side - 2 * OverviewGrid.pad
            #expect(layout.boardSide == CGFloat(layout.square * 8))
            #expect(CGFloat(layout.columns) * layout.boardSide + CGFloat(layout.columns - 1) * OverviewGrid.columnGap <= inner)
            #expect(layout.columns == 1 || layout.boardSide >= OverviewGrid.leastBoard - 8)
        }
        #expect(grid(12, 1216).columns == 5)
    }

    @Test("Tiles sit 28 points apart across and 24 down, inside their container's header and padding")
    func spacing() {
        let layout = grid(12, 1216)
        let first = layout.frame(of: 0), second = layout.frame(of: 1)
        #expect(second.minX - first.maxX == OverviewGrid.columnGap)
        #expect(layout.frame(of: layout.columns).minY - first.maxY == OverviewGrid.rowGap)
        #expect(first.minY == OverviewGrid.header + OverviewGrid.pad)
        #expect(layout.containers.count == 1 && layout.containers[0].contains(layout.frame(of: 11)))
    }

    @Test("Containers stack 16 apart, a row group draws lines, and the page scrolls only when it is taller")
    func containers() {
        let groups = [
            OverviewGroup(title: "Challenges", count: 2, rows: true), OverviewGroup(title: "Your move", count: 4),
            OverviewGroup(title: "Waiting", count: 7),
        ]
        let layout = OverviewGrid(groups: groups, in: CGSize(width: 1216, height: 800))
        #expect(layout.containers.count == 3)
        #expect(layout.containers[1].minY - layout.containers[0].maxY == OverviewGrid.containerGap)
        #expect(layout.isRow(0) && layout.isRow(1) && !layout.isRow(2))
        #expect(layout.frame(of: 0).height == OverviewGrid.lineHeight)
        #expect(layout.scrolls == (layout.contentHeight > 800))
        #expect(layout.maxScroll == max(0, layout.contentHeight - 800))
    }

    @Test("Up and down cross from one container to the next, to the nearest tile")
    func crossing() {
        let layout = OverviewGrid(
            groups: [OverviewGroup(title: "Your move", count: 2), OverviewGroup(title: "Waiting", count: 3)],
            in: CGSize(width: 1216, height: 900))
        #expect(layout.move(1, .down) == 3)
        #expect(layout.move(3, .up) == 1)
        #expect(layout.move(4, .down) == 4)
    }

    @Test("The target frame stops at the grid's edges and never wraps")
    func edges() {
        let layout = grid(8, 700)
        // Three columns: rows are 0 1 2, 3 4 5, 6 7.
        #expect(layout.move(0, .left) == 0)
        #expect(layout.move(0, .up) == 0)
        #expect(layout.move(2, .right) == 2)
        #expect(layout.move(3, .left) == 3)
        #expect(layout.move(7, .right) == 7)
        #expect(layout.move(7, .down) == 7)
        #expect(layout.move(4, .up) == 1)
        #expect(layout.move(4, .down) == 7)
        #expect(layout.move(1, .right) == 2)
        #expect(layout.move(1, .left) == 0)
        // Down from a column the last row lacks lands on the last tile.
        #expect(layout.move(5, .down) == 7)
        #expect(layout.move(2, .down) == 5)
    }

    @Test("A single tile and an empty grid hold the frame still")
    func tiny() {
        let one = grid(1, 801)
        for direction: OverviewGrid.Direction in [.left, .right, .up, .down] { #expect(one.move(0, direction) == 0) }
        #expect(grid(0, 801).move(0, .down) == 0)
    }

    @Test("A point finds its tile, and the gap between tiles finds none")
    func hitTest() {
        let layout = grid(8, 801)
        let second = layout.frame(of: 1)
        #expect(layout.index(at: CGPoint(x: second.midX, y: second.midY)) == 1)
        #expect(layout.index(at: CGPoint(x: second.minX - 10, y: second.midY)) == nil)
        #expect(layout.index(at: CGPoint(x: second.midX, y: second.maxY + 10)) == nil)
    }

    // The view

    private func started(_ count: Int = 0) async -> Harness {
        let harness = Harness.make(fillers: count)
        await harness.model.start()
        return harness
    }

    private func overview(_ harness: Harness, side: CGFloat = 801) -> OverviewPanel {
        let panel = OverviewPanel(model: harness.model)
        panel.place(in: CGRect(x: 0, y: 0, width: side, height: side))
        panel.layout()
        return panel
    }

    @Test("The Games page shows the challenge as a line and the eight games as tiles, the frame on the first game")
    func eightGames() async {
        let harness = await started()
        #expect(await eventually { harness.model.rows.contains { $0.group == .challenges } })
        let panel = overview(harness)
        #expect(panel.content.items.filter { $0.kind == .game }.count == 8)
        #expect(panel.content.items.first?.kind == .challenge && panel.grid.isRow(0))
        #expect(panel.grid.columns == 3)
        #expect(panel.target == panel.content.items.first { $0.kind == .game }?.id)
    }

    @Test("Arrow keys move the target frame and Return opens the game it is on")
    func keys() async {
        let harness = await started()
        let panel = overview(harness)
        let ids = panel.content.items.filter { $0.kind == .game }.map(\.id)
        panel.moveTarget(.right)
        #expect(panel.target == ids[1])
        panel.moveTarget(.up)
        #expect(panel.target == ids[1], "the challenge line above takes no frame")
        panel.moveTarget(.left)
        #expect(panel.target == ids[0])
        panel.openTarget()
        await panel.pending?.value
        #expect(harness.model.surface == .game(ids[0]))
    }

    @Test("Fifty games scroll, the frame keeps itself in view, and a wheel never passes the ends")
    func fifty() async {
        let harness = await started(42)
        let panel = overview(harness)
        #expect(panel.grid.scrolls)
        for _ in 0..<9 { panel.moveTarget(.down) }
        let index = panel.content.items.firstIndex { $0.id == panel.target } ?? 0
        let tile = panel.grid.frame(of: index)
        #expect(index > 0)
        #expect(tile.minY >= panel.scroll && tile.maxY <= panel.scroll + 801)
        #expect(panel.scroll <= panel.grid.maxScroll)
    }

    @Test("The target stays on its game when the list changes under it")
    func targetStays() async {
        let harness = await started()
        let panel = overview(harness)
        panel.moveTarget(.right)
        let held = panel.target
        harness.model.railView = .watch
        harness.model.railView = .games
        panel.refresh()
        #expect(panel.target == held)
    }

    @Test("Small boards are drawn once per position and kept")
    func kept() async {
        let harness = await started()
        let panel = overview(harness)
        // Everything from here to the last read runs without a suspension, so no other test can draw in between.
        let drawn = MiniBoard.drawn
        panel.layout()
        panel.refresh()
        panel.moveTarget(.right)
        #expect(MiniBoard.drawn == drawn)
    }

    @Test("Each tile reads its opponent, whose move it is and the time left")
    func accessibility() async {
        let harness = await started()
        let panel = overview(harness)
        #expect(panel.accessibilityRole() == .grid)
        let children = panel.accessibilityChildren() ?? []
        #expect(children.count == panel.content.items.count)
        let labels = children.compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
        #expect(labels.contains { $0.hasPrefix("Danvers, your move, ") && $0.hasSuffix(" left") })
        #expect(labels.contains("Ishida, open on lichess.org"))
    }
}
