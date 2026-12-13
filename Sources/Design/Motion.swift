import CoreGraphics
import Foundation

/// A spring as the motion spec names it: by perceptual duration and bounce, or by stiffness and damping.
public enum Spring: Sendable, Hashable {
    case perceptual(duration: TimeInterval, bounce: Double)
    case physical(stiffness: Double, damping: Double)
}

/// A cubic Bezier timing curve.
public struct TimingCurve: Sendable, Hashable {
    public let x1: Float
    public let y1: Float
    public let x2: Float
    public let y2: Float
}

/// Every motion primitive and constant in spec/05 under the spec's name. Seconds unless a name says otherwise.
public enum Motion {
    public static let lift = Spring.perceptual(duration: 0.18, bounce: 0)
    public static let follow = Spring.physical(stiffness: 500, damping: 40)
    public static let snap = Spring.physical(stiffness: 350, damping: 38)
    public static let snapThrown = Spring.physical(stiffness: 350, damping: 30)
    public static let snapThrownSpeed: CGFloat = 600
    public static let home = snap
    public static let arrive = Spring.perceptual(duration: 0.30, bounce: 0)
    public static let exit = Spring.perceptual(duration: 0.18, bounce: 0)
    public static let relayout = Spring.perceptual(duration: 0.25, bounce: 0)

    public static let markDuration: TimeInterval = 0.15
    public static let markCurve = TimingCurve(x1: 0.23, y1: 0.88, x2: 0.26, y2: 0.92)

    public static let dragThreshold: CGFloat = 3
    public static let magnet: CGFloat = 0.25
    public static let projectionRate: CGFloat = 0.998
    public static let projectionFloor: CGFloat = 300
    public static let projectionCap: CGFloat = 1
    public static let beat: TimeInterval = 0.030
    public static let skipWindow: TimeInterval = 0.150
    public static let hold: TimeInterval = 1.0
    public static let unseenBeat: TimeInterval = 0.400
    public static let unseenFade: TimeInterval = 0.300
    public static let resultBeat: TimeInterval = 0.400
    public static let resultDead: TimeInterval = 1.0
    public static let reducedDissolve: TimeInterval = 0.120

    /// How far a release carries on, in points, before the cap. Velocity is in points a second.
    public static func projectedDistance(velocity: CGFloat) -> CGFloat {
        velocity * projectionRate / (1 - projectionRate) / 1000
    }
}

/// A shadow layer under a piece. Blur and offset are in squares when `inSquares` is set, else in points.
public struct ShadowSpec: Sendable, Hashable {
    public let blur: CGFloat
    public let offset: CGFloat
    public let alpha: CGFloat
    public let inSquares: Bool
}

/// One column of the lift table. The rise is up the screen, in squares.
public struct LiftState: Sendable, Hashable {
    public let rise: CGFloat
    public let scale: CGFloat
    public let contactShadow: ShadowSpec?
    public let castShadow: ShadowSpec?
}

/// The lift table from spec/05. Chase's call on 3 December: the lifted piece 10 percent larger, 0.12 of a square up,
/// with a deeper cast shadow, so a piece in the hand reads as held.
public enum Lift {
    public static let rest = LiftState(
        rise: 0, scale: 1.00,
        contactShadow: ShadowSpec(blur: 1.5, offset: 1, alpha: 0.30, inSquares: false),
        castShadow: nil
    )
    public static let lifted = LiftState(
        rise: 0.12, scale: 1.10,
        contactShadow: nil,
        castShadow: ShadowSpec(blur: 0.14, offset: 0.16, alpha: 0.26, inSquares: true)
    )
}
