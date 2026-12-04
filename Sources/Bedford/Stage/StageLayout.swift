import CoreGraphics
import Design

/// Where everything in the window sits, in points counted from the content's top left. Every origin and size is a whole
/// number, and nothing here reads a mode: the board and the sidebar's rectangle are the same whether it shows or not.
public struct StageGeometry: Sendable, Hashable {
    public var content: CGSize
    public var square: Int
    /// Nine squares: half a square of clear field round the board, where the coordinates sit.
    public var module: CGRect
    public var board: CGRect
    public var topStrip: CGRect
    public var bottomStrip: CGRect
    public var rail: CGRect
    public var panelWidth: Int
    /// Everything right of the sidebar: the header across its top, then the page or the game.
    public var page: CGRect
    public var header: CGRect
    /// Under the header, where the overview's containers draw and scroll.
    public var pageBody: CGRect
    /// The game container beside the board.
    public var column: CGRect
    public var evaluationBar: CGRect

    /// The row of the lower strip that carries the status line, and the row under it that carries the player.
    public var statusRow: CGRect {
        CGRect(x: bottomStrip.minX, y: bottomStrip.minY, width: bottomStrip.width, height: StageMetrics.row)
    }

    public var playerRow: CGRect {
        CGRect(x: bottomStrip.minX, y: bottomStrip.minY + StageMetrics.row, width: bottomStrip.width, height: StageMetrics.row)
    }

    public var sideMargin: CGFloat { min(module.minX, content.width - module.maxX) }
}

/// The few lengths Design does not name. Each is spec/02 or spec/03 restated, or half of a strip.
public enum StageMetrics {
    /// A strip is two rows of this height. The player's strip puts the status line in the upper one.
    public static let row: CGFloat = Metrics.strip / 2
    /// Taken pieces stand 16 points high, as spec/02 asks. A repeated piece steps forward by `takenAdvance`.
    /// The evaluation bar: 10 points wide, 14 points from the board, the board's full height.
    public static let evalBarWidth: CGFloat = 10
    public static let evalBarGap: CGFloat = 14
    public static let takenHeight: CGFloat = 16
    public static let takenAdvance: CGFloat = 9
    public static let takenGroupGap: CGFloat = 6
    public static let textGap: CGFloat = 8
    public static let clockPlatePadding: CGFloat = 8
    public static let clockPlateRadius: CGFloat = 6
    public static let clockDigits = 8
    public static let buttonHeight: CGFloat = 22
    /// What a press on a button reaches. The plate is drawn at `buttonHeight`, centered in this.
    public static let buttonHitHeight: CGFloat = 28
    public static let buttonPadding: CGFloat = 10
    public static let buttonGap: CGFloat = 8
    /// The player's name keeps this much of its row when the status line takes more than its share. A question takes
    /// the whole row, since it needs every word.
    public static let leastName: CGFloat = 40
    public static let buttonRadius: CGFloat = 6
    public static let focusRingOutset: CGFloat = 2
    public static let focusRingStroke: CGFloat = Metrics.Marks.frameStroke
    public static let panelSlide: CGFloat = 24
    /// The page keeps this much clear field from the sidebar and from the window's right edge.
    public static let pageInset: CGFloat = 24
    /// The title's row and the chips' row.
    public static let headerHeight: CGFloat = 92
    public static let bodyGap: CGFloat = 8
    /// Between the matte and the game container; the evaluation bar stands in it.
    public static let columnGap: CGFloat = 34
    public static let columnFloor: CGFloat = 320
    public static let bottomPad: CGFloat = 24
}

public enum StageLayout {
    /// The smallest content size: the narrowest sidebar, a 44 pt square's module, the game container's floor, and the
    /// header and strips above and below the module.
    public static var minimumContentSize: CGSize {
        let q = CGFloat(Metrics.minSquare)
        let width = CGFloat(Metrics.panelFloor) + Metrics.inset + 2 * StageMetrics.pageInset + 9 * q + StageMetrics.columnGap
            + StageMetrics.columnFloor
        let height = StageMetrics.headerHeight + 2 * Metrics.strip + 2 * Metrics.gap + 9 * q + StageMetrics.bottomPad
        return CGSize(width: ceil(width / 8) * 8, height: ceil(height))
    }

    /// The largest whole square whose module fits under the header between the strips, and beside the game container's
    /// floor. Showing or hiding the sidebar never changes it.
    public static func square(for content: CGSize) -> Int {
        let grid = Metrics.grid(content: content)
        let page = content.width - CGFloat(grid.panel) - Metrics.inset - 2 * StageMetrics.pageInset
        let tall = content.height - StageMetrics.headerHeight - 2 * Metrics.strip - 2 * Metrics.gap - StageMetrics.bottomPad
        let wide = page - StageMetrics.columnGap - StageMetrics.columnFloor
        return max(Metrics.minSquare, Int(min(tall, wide) / 9))
    }

    /// The board alone, centered, with a strip of clear field above and below it for the clocks and the line.
    public static func focus(content raw: CGSize) -> StageGeometry {
        var g = make(content: raw)
        let width = Int(g.content.width), height = Int(g.content.height)
        let strip = Int(Metrics.strip), gap = Int(Metrics.gap)
        let q = max(Metrics.minSquare, min(height - 2 * (strip + 2 * gap), width - 2 * Int(StageMetrics.pageInset)) / 9)
        let side = 9 * q, half = q / 2
        let x = (width - side) / 2, y = (height - side) / 2
        func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        g.square = q
        g.module = rect(x, y, side, side)
        g.board = rect(x + half, y + half, 8 * q, 8 * q)
        g.topStrip = rect(x, y - gap - strip, side, strip)
        g.bottomStrip = rect(x, y + side + gap, side, strip)
        return g
    }

    public static func make(content raw: CGSize) -> StageGeometry {
        let content = CGSize(width: raw.width.rounded(.down), height: raw.height.rounded(.down))
        let grid = Metrics.grid(content: content)
        let q = square(for: content)
        let side = 9 * q
        let strip = Int(Metrics.strip), gap = Int(Metrics.gap), inset = Int(Metrics.inset)
        let panel = grid.panel
        let pageX = inset + panel + Int(StageMetrics.pageInset)
        let pageWidth = max(0, Int(content.width) - pageX - Int(StageMetrics.pageInset))
        let header = Int(StageMetrics.headerHeight)
        let moduleX = pageX
        let moduleY = header + strip + gap
        let half = q / 2
        let columnX = moduleX + side + Int(StageMetrics.columnGap)
        let top = moduleY - gap - strip
        let bottom = moduleY + side + gap + strip
        func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        let bodyY = header + Int(StageMetrics.bodyGap)
        return StageGeometry(
            content: content, square: q,
            module: rect(moduleX, moduleY, side, side),
            board: rect(moduleX + half, moduleY + half, 8 * q, 8 * q),
            topStrip: rect(moduleX, top, side, strip),
            bottomStrip: rect(moduleX, moduleY + side + gap, side, strip),
            rail: rect(inset, inset, panel, Int(content.height) - 2 * inset),
            panelWidth: panel,
            page: rect(pageX, 0, pageWidth, Int(content.height)),
            header: rect(pageX, 0, pageWidth, header),
            pageBody: rect(pageX, bodyY, pageWidth, max(0, Int(content.height) - bodyY)),
            column: rect(columnX, top, max(0, pageX + pageWidth - columnX), bottom - top),
            evaluationBar: rect(moduleX + side + 12, moduleY + half, Int(StageMetrics.evalBarWidth), 8 * q)
        )
    }
}
