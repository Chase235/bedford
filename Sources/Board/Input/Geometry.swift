import CoreGraphics
import Design
import Rules

/// Points, origin at the top left of the board, y down. Orientation names the side at the bottom.
struct BoardGeometry: Equatable, Sendable {
    var q: CGFloat
    var orientation: Side

    var side: CGFloat { q * 8 }

    func column(_ square: Square) -> Int { orientation == .white ? square.file : 7 - square.file }

    func row(_ square: Square) -> Int { orientation == .white ? 7 - square.rank : square.rank }

    func square(column: Int, row: Int) -> Square? {
        Square(file: orientation == .white ? column : 7 - column, rank: orientation == .white ? 7 - row : row)
    }

    func rect(_ square: Square) -> CGRect {
        CGRect(x: CGFloat(column(square)) * q, y: CGFloat(row(square)) * q, width: q, height: q)
    }

    func center(_ square: Square) -> CGPoint {
        CGPoint(x: (CGFloat(column(square)) + 0.5) * q, y: (CGFloat(row(square)) + 0.5) * q)
    }

    func square(at point: CGPoint) -> Square? {
        guard q > 0, point.x >= 0, point.y >= 0, point.x < side, point.y < side else { return nil }
        return square(column: Int(point.x / q), row: Int(point.y / q))
    }
}

enum DragMath {
    /// The legal square a pointer position counts as. `aliases` maps a square that stands for another, such as a
    /// rook the king moves onto, to the square the move really ends on.
    static func destination(
        at point: CGPoint, legal: Set<Square>, aliases: [Square: Square] = [:], geometry: BoardGeometry
    ) -> Square? {
        if let square = geometry.square(at: point) {
            if legal.contains(square) { return square }
            if let target = aliases[square], legal.contains(target) { return target }
        }
        let reach = geometry.q * Motion.magnet
        var best: (square: Square, distance: CGFloat)?
        for square in legal {
            let rect = geometry.rect(square)
            guard rect.insetBy(dx: -reach, dy: -reach).contains(point) else { continue }
            let d = hypot(point.x - rect.midX, point.y - rect.midY)
            if best == nil || d < best!.distance { best = (square, d) }
        }
        return best?.square
    }

    /// Where a fast release would carry on to, or nil when it is slower than the floor.
    static func projected(from point: CGPoint, velocity: CGPoint, q: CGFloat) -> CGPoint? {
        let speed = hypot(velocity.x, velocity.y)
        guard speed > Motion.projectionFloor else { return nil }
        var dx = velocity.x * Motion.projectionRate / (1 - Motion.projectionRate) / 1000
        var dy = velocity.y * Motion.projectionRate / (1 - Motion.projectionRate) / 1000
        let length = hypot(dx, dy)
        let cap = q * Motion.projectionCap
        if length > cap {
            dx *= cap / length
            dy *= cap / length
        }
        return CGPoint(x: point.x + dx, y: point.y + dy)
    }

    /// The mean velocity over the last tenth of a second of samples.
    static func velocity(_ samples: [(t: Double, p: CGPoint)]) -> CGPoint {
        guard let last = samples.last else { return .zero }
        let window = samples.filter { last.t - $0.t <= 0.1 }
        guard let first = window.first, last.t - first.t > 0.004 else { return .zero }
        let dt = last.t - first.t
        return CGPoint(x: (last.p.x - first.p.x) / dt, y: (last.p.y - first.p.y) / dt)
    }
}
