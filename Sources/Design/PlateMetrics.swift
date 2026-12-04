import CoreGraphics

/// The plate the wordmark sits on at the foot of the sidebar card (spec/02 "The plate"). Its height comes from the
/// wordmark's height and the golden ratio, so nothing is typed in here but the drawing's box and its optical center,
/// which a test measures again from the path data.
extension Metrics {
    public enum Wordmark {
        /// The drawing's box, from `Resources/bedford-wordmark.svg`.
        public static let size = CGSize(width: 110.218, height: 22.163)
    }

    public enum Plate {
        public static let ratio: CGFloat = (1 + CGFloat(5).squareRoot()) / 2
        /// Above and below the wordmark's box.
        public static let padding: CGFloat = ratio * Wordmark.size.height
        /// From the plate's top edge to the card's bottom edge.
        public static let height: CGFloat = Wordmark.size.height + 2 * padding
        /// Where the eye reads the wordmark's center, in the drawing's points from its top left: the centroid of the
        /// filled area, counters taken out.
        public static let opticalCenter = CGPoint(x: 54.644, y: 12.601)
    }
}
