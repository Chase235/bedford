import CoreGraphics

/// What the grid rule yields: the square, the module of nine squares, and the width of the rail.
public struct GridMetrics: Sendable, Hashable {
    public let square: Int
    public let module: Int
    public let panel: Int
}

/// Points. pli's inset, gap, padding, strip and card radius stand (spec/02).
public enum Metrics {
    public static let inset: CGFloat = 10
    public static let gap: CGFloat = 10
    public static let padding: CGFloat = 20
    public static let strip: CGFloat = 48
    public static let cardRadius: CGFloat = 12

    public static let minSquare = 44
    public static let panelFloor = 200
    public static let panelCeiling = 320
    public static let panelShare = 0.1459

    /// spec/02 "The grid". The square is the largest whole number whose module fits between the strips, never under 44.
    public static func grid(content: CGSize) -> GridMetrics {
        let usable = Int(content.height) - 2 * Int(inset) - 2 * Int(strip) - 2 * Int(gap)
        let square = max(minSquare, usable / 9)
        let panel = Int(((Double(content.width) - 2 * inset) * panelShare).rounded())
        return GridMetrics(square: square, module: 9 * square, panel: min(panelCeiling, max(panelFloor, panel)))
    }

    /// Mark sizes. Shares are of one square, and a name ending in Stroke, Inset or Seat is in points.
    public enum Marks {
        public static let legalDot: CGFloat = 1.0 / 6
        public static let ring: CGFloat = 0.9
        public static let ringStroke: CGFloat = 2
        public static let arrowShaft: CGFloat = 0.14
        /// Radius of the circle round a square's centre where an arrow's shaft starts.
        /// The dark edge round an arrow, in points, centred on its outline.
        public static let arrowKeyline: CGFloat = 1
        public static let arrowTail: CGFloat = 0.18
        public static let frameStroke: CGFloat = 1.5
        public static let frameInset: CGFloat = 3
        public static let frameSeat: CGFloat = 1
        public static let increasedContrastStroke: CGFloat = 0.5
    }

    /// Where pieces stand, as shares of one square.
    public enum Pieces {
        public static let baseline: CGFloat = 0.12
        public static let outline: CGFloat = 1.0 / 48
        public static let kingHeight: CGFloat = 0.78
        public static let queenHeight: CGFloat = 0.74
        public static let bishopHeight: CGFloat = 0.70
        public static let knightHeight: CGFloat = 0.69
        public static let rookHeight: CGFloat = 0.62
        public static let pawnHeight: CGFloat = 0.56
    }
}
