import CoreGraphics
import QuartzCore

/// The path a board takes between its tile and its place, in the stage's coordinates. Pose 0 is the board standing on
/// the tile and pose 1 is the board at rest. The board's layout frame is never touched: the pose is a transform about
/// the board's center, so a travel lays nothing out.
struct TileTravel: Equatable {
    enum Direction: Equatable { case opening, closing }

    var tile: CGRect
    var rest: CGRect

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    func rect(at pose: CGFloat) -> CGRect {
        let side = Self.lerp(tile.width, rest.width, pose)
        let x = Self.lerp(tile.midX, rest.midX, pose), y = Self.lerp(tile.midY, rest.midY, pose)
        return CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
    }

    func transform(at pose: CGFloat) -> CATransform3D {
        let now = rect(at: pose)
        let move = CATransform3DMakeTranslation(now.midX - rest.midX, now.midY - rest.midY, 0)
        let scale = now.width / rest.width
        return CATransform3DScale(move, scale, scale, 1)
    }

    /// The grid is as clear as the board is near its place.
    func gridOpacity(at pose: CGFloat) -> Float { Float(1 - pose) }

    /// Whether a tile's board square lies wholly inside the grid's visible rectangle.
    static func isInView(_ board: CGRect, within bounds: CGRect) -> Bool { bounds.contains(board) }
}
