import AppKit

/// Turns wheel and trackpad travel into whole rows. A trackpad reports points, a wheel reports lines, and what is
/// left over short of a row is kept for the next event so a slow drag still arrives.
struct WheelSteps {
    private var scrolled: CGFloat = 0

    mutating func steps(delta: CGFloat, precise: Bool, pitch: CGFloat) -> Int {
        scrolled -= precise ? delta : delta * pitch
        let whole = Int(scrolled / pitch)
        guard whole != 0 else { return 0 }
        scrolled -= CGFloat(whole) * pitch
        return whole
    }

    mutating func steps(for event: NSEvent, pitch: CGFloat) -> Int {
        steps(delta: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas, pitch: pitch)
    }
}

extension PaletteRowsView {
    static var pitch: CGFloat {
        OverlayMetrics.paletteRowPadding * 2 + OverlayMetrics.paletteRowText + OverlayMetrics.paletteRowGap
    }
}
