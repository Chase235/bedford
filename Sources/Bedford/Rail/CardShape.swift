import CoreGraphics

/// The card's outline with the continuous corners Core Animation draws for `cornerCurve = .continuous`.
enum CardShape {
    /// How far a continuous corner reaches along each edge, in radii.
    static let extent: CGFloat = 1.52866483

    static func path(in rect: CGRect, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard rect.width > 0, rect.height > 0 else { return path }
        let r = max(0, min(radius, min(rect.width, rect.height) / 2 / extent))
        guard r > 0 else {
            path.addRect(rect)
            return path
        }
        typealias Corner = (_ along: CGFloat, _ across: CGFloat) -> CGPoint
        let topRight: Corner = { CGPoint(x: rect.maxX - $0 * r, y: rect.minY + $1 * r) }
        let bottomRight: Corner = { CGPoint(x: rect.maxX - $1 * r, y: rect.maxY - $0 * r) }
        let bottomLeft: Corner = { CGPoint(x: rect.minX + $0 * r, y: rect.maxY - $1 * r) }
        let topLeft: Corner = { CGPoint(x: rect.minX + $1 * r, y: rect.minY + $0 * r) }
        func turn(_ p: Corner) {
            path.addLine(to: p(extent, 0))
            path.addCurve(to: p(0.66993427, 0.06549600), control1: p(1.08849323, 0), control2: p(0.86840689, 0))
            path.addLine(to: p(0.63149399, 0.07491100))
            path.addCurve(to: p(0.07491100, 0.63149399), control1: p(0.37282392, 0.16905899), control2: p(0.16905899, 0.37282392))
            path.addLine(to: p(0.06549600, 0.66993427))
            path.addCurve(to: p(0, extent), control1: p(0, 0.86840689), control2: p(0, 1.08849323))
        }
        path.move(to: CGPoint(x: rect.minX + extent * r, y: rect.minY))
        turn(topRight)
        turn(bottomRight)
        turn(bottomLeft)
        turn(topLeft)
        path.closeSubpath()
        return path
    }

    /// The card's outline from `top` down to its bottom edge: a straight top edge and the card's own bottom corners,
    /// counted from that top edge's left end.
    static func foot(cardSize: CGSize, top: CGFloat, radius: CGFloat) -> CGPath {
        let strip = CGRect(x: 0, y: top, width: cardSize.width, height: max(0, cardSize.height - top))
        let outline = path(in: CGRect(origin: .zero, size: cardSize), radius: radius)
        var up = CGAffineTransform(translationX: 0, y: -top)
        return outline.intersection(CGPath(rect: strip, transform: nil)).copy(using: &up) ?? CGMutablePath()
    }
}
