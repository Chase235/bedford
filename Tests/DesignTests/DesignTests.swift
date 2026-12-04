import CoreGraphics
import Testing

@testable import Design

@Suite struct GridTests {
    @Test(arguments: [
        (CGSize(width: 1512, height: 944), 89, 801, 218),
        (CGSize(width: 1920, height: 1080), 104, 936, 277),
        (CGSize(width: 2560, height: 1440), 144, 1296, 320),
        (CGSize(width: 840, height: 532), 44, 396, 200),
    ])
    func reproducesTheSpecTable(content: CGSize, square: Int, module: Int, panel: Int) {
        let grid = Metrics.grid(content: content)
        #expect(grid.square == square)
        #expect(grid.module == module)
        #expect(grid.panel == panel)
    }

    @Test func squareNeverFallsUnder44() {
        #expect(Metrics.grid(content: CGSize(width: 600, height: 300)).square == 44)
    }
}

@Suite struct ClockTests {
    @Test func thirtySecondGame() {
        #expect(ClockRules.realTimeLowThreshold(initial: .seconds(30)) == .seconds(6))
        #expect(ClockRules.isLowRealTime(remaining: .seconds(5), initial: .seconds(30)))
        #expect(!ClockRules.isLowRealTime(remaining: .seconds(6), initial: .seconds(30)))
        #expect(ClockRules.realTimeLowThreshold(initial: .seconds(5)) == .seconds(2))
    }

    @Test func tenMinuteGame() {
        #expect(ClockRules.realTimeLowThreshold(initial: .seconds(600)) == .seconds(60))
        #expect(ClockRules.isLowRealTime(remaining: .seconds(59), initial: .seconds(600)))
        #expect(!ClockRules.isLowRealTime(remaining: .seconds(60), initial: .seconds(600)))
        #expect(ClockRules.realTimeLowThreshold(initial: .seconds(60)) == .seconds(10))
    }

    @Test func threeDayCorrespondenceGame() {
        let period = Duration.seconds(3 * 86_400)
        #expect(ClockRules.correspondenceLowThreshold(period: period) == .seconds(9 * 3600))
        #expect(ClockRules.isLowCorrespondence(remaining: .seconds(8 * 3600), period: period))
        #expect(!ClockRules.isLowCorrespondence(remaining: .seconds(10 * 3600), period: period))
        #expect(ClockRules.correspondenceLowThreshold(period: .seconds(86_400)) == .seconds(6 * 3600))
    }
}

@Suite struct TokenTests {
    @Test func graphiteAndDayKeepPliValues() {
        #expect(ColorTokens.graphite.accent.description == "#D4BC82")
        #expect(ColorTokens.day.accent.description == "#C4623B")
        #expect(ColorTokens.day.bg.description == "#ECE6DE")
        #expect(Appearance.graphite.colors == .graphite)
    }

    @Test func boardTokensMatchTheSpec() {
        let colors = ColorTokens.day
        #expect(colors.squareDark.description == "#66615A")
        #expect(colors.squareLight.description == "#8D877E")
        #expect(colors.pieceLight.description == "#F2EEE8")
        #expect(colors.pieceDark.description == "#121110")
        #expect(colors.keyline.description == "#131211")
        #expect(ColorTokens.graphite.squareDark == colors.squareDark)
    }

    @Test func projectionCarriesHalfASecondOfVelocity() {
        #expect(abs(Motion.projectedDistance(velocity: 1000) - 499) < 0.001)
    }
}

@Suite struct BoardAlphaTests {
    @Test func marksReadOnBothSquareTones() {
        #expect(BoardAlpha.lastMove == 0.40)
        #expect(BoardAlpha.placed == 0.32)
        #expect(BoardAlpha.arrow == 0.70)
        #expect(BoardAlpha.lastMoveIncreased > BoardAlpha.lastMove)
        #expect(Metrics.Marks.arrowKeyline == 1)
    }
}

@Suite struct PlateMetricsTests {
    @Test func heightComesFromTheWordmarkAndTheGoldenRatio() {
        #expect(abs(Double(Metrics.Plate.ratio) - 1.6180339887) < 1e-6)
        #expect(Metrics.Plate.padding == Metrics.Plate.ratio * Metrics.Wordmark.size.height)
        #expect(Metrics.Plate.height == Metrics.Wordmark.size.height + 2 * Metrics.Plate.padding)
        #expect(abs(Metrics.Plate.height - 93.885) < 0.01)
    }

    @Test func theOppositePaletteIsTheOtherOne() {
        #expect(Appearance.graphite.opposite == .day)
        #expect(Appearance.day.opposite == .graphite)
    }
}
