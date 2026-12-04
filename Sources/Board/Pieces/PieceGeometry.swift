import CoreGraphics

/// Path helpers on the 100 unit design grid. y runs down; the baseline is y 88.
enum PieceGeo {
    static func rrect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), cornerWidth: r, cornerHeight: r, transform: nil)
    }

    static func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: nil)
    }

    /// A closed polygon whose every corner is rounded by its own radius.
    static func poly(_ v: [(CGFloat, CGFloat, CGFloat)]) -> CGPath {
        let p = CGMutablePath()
        let n = v.count
        let first = CGPoint(x: (v[n - 1].0 + v[0].0) / 2, y: (v[n - 1].1 + v[0].1) / 2)
        p.move(to: first)
        for i in 0..<n {
            let a = v[i], b = v[(i + 1) % n]
            p.addArc(tangent1End: CGPoint(x: a.0, y: a.1), tangent2End: CGPoint(x: b.0, y: b.1), radius: a.2)
        }
        p.closeSubpath()
        return p
    }

    /// A symmetric stem about x 50 that flares from a narrow top to a wide bottom, with concave sides.
    static func bell(_ y0: CGFloat, _ w0: CGFloat, _ y1: CGFloat, _ w1: CGFloat, belly: CGFloat = 0.2) -> CGPath {
        let p = CGMutablePath()
        let h = y1 - y0
        p.move(to: CGPoint(x: 50 - w0 / 2, y: y0))
        p.addQuadCurve(to: CGPoint(x: 50 - w1 / 2, y: y1), control: CGPoint(x: 50 - w0 / 2, y: y1 - h * belly))
        p.addLine(to: CGPoint(x: 50 + w1 / 2, y: y1))
        p.addQuadCurve(to: CGPoint(x: 50 + w0 / 2, y: y0), control: CGPoint(x: 50 + w0 / 2, y: y1 - h * belly))
        p.closeSubpath()
        return p
    }

    static func union(_ parts: [CGPath]) -> CGPath {
        parts.dropFirst().reduce(parts[0]) { $0.union($1, using: .winding) }
    }

    static func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x0, y: y0))
        p.addLine(to: CGPoint(x: x1, y: y1))
        return p
    }
}
