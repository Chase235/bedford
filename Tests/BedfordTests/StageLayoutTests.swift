import CoreGraphics
import Design
import Testing

@testable import BedfordApp

@Suite("Stage layout")
struct StageLayoutTests {
    @Test("The sidebar keeps the grid rule's width, and the module fits under the header and beside the game container", arguments: [
        (CGSize(width: 1512, height: 944), 218), (CGSize(width: 1920, height: 1080), 277), (CGSize(width: 2560, height: 1440), 320),
        (CGSize(width: 1008, height: 628), 200),
    ])
    func table(content: CGSize, panel: Int) {
        let g = StageLayout.make(content: content)
        #expect(g.panelWidth == panel && Int(g.rail.width) == panel)
        #expect(Int(g.module.width) == 9 * g.square)
        #expect(g.square == StageLayout.square(for: content))
        #expect(g.column.width >= StageMetrics.columnFloor || g.square == Metrics.minSquare)
    }

    @Test("The smallest window holds the narrowest sidebar, a 44 point square's module and the game container's floor")
    func smallest() {
        #expect(StageLayout.minimumContentSize == CGSize(width: 1008, height: 628))
    }

    @Test("At odd sizes every length is whole, and the header, strips, module and game container stack as drawn", arguments: [
        CGSize(width: 1100, height: 700), CGSize(width: 1333, height: 777), CGSize(width: 1181, height: 1003),
        CGSize(width: 1512, height: 982),
    ])
    func odd(content: CGSize) {
        let g = StageLayout.make(content: content)
        for rect in [g.module, g.board, g.topStrip, g.bottomStrip, g.rail, g.header, g.column, g.pageBody] {
            for value in [rect.minX, rect.minY, rect.width, rect.height] { #expect(value == value.rounded()) }
        }
        #expect(g.square >= Metrics.minSquare)
        #expect(g.board.width == CGFloat(8 * g.square) && g.module.contains(g.board))
        #expect(g.module.minX == g.page.minX && g.rail.maxX + StageMetrics.pageInset == g.page.minX)
        #expect(g.header.maxY + g.topStrip.height + Metrics.gap == g.module.minY)
        #expect(g.topStrip.maxY + Metrics.gap == g.module.minY && g.bottomStrip.minY == g.module.maxY + Metrics.gap)
        #expect(g.topStrip.width == g.module.width)
        #expect(g.column.minX == g.module.maxX + StageMetrics.columnGap && g.column.maxX == g.page.maxX)
        #expect(g.evaluationBar.minX > g.module.maxX && g.evaluationBar.maxX < g.column.minX)
        #expect(g.bottomStrip.maxY <= content.height)
    }
}
