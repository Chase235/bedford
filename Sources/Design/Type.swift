import CoreGraphics

/// The three faces. New York and SF are the system's.
public enum TypeFace: Sendable, Hashable {
    case sfPro, sfMono, newYork
}

/// A type role from spec/03: face, size in points, tracking as a share of the size, and its color token.
public struct TypeRole: Sendable, Hashable {
    public let face: TypeFace
    public let size: CGFloat
    public let tracking: CGFloat
    public let color: ColorToken
    public let tabularFigures: Bool
}

/// The roles. Two sizes per family at most, and brightness carries hierarchy.
public enum TypeRoles {
    public static let name = TypeRole(face: .sfPro, size: 13, tracking: 0, color: .text, tabularFigures: false)
    public static let nameFinished = TypeRole(face: .sfPro, size: 13, tracking: 0, color: .textFaint, tabularFigures: false)
    public static let label = TypeRole(face: .sfPro, size: 11, tracking: 0.02, color: .textFaint, tabularFigures: false)
    public static let data = TypeRole(face: .sfMono, size: 11, tracking: 0, color: .textFaint, tabularFigures: true)
    public static let dataRaised = TypeRole(face: .sfMono, size: 11, tracking: 0, color: .textDim, tabularFigures: true)
    public static let resultMark = TypeRole(face: .sfMono, size: 11, tracking: 0, color: .textDim, tabularFigures: true)
    public static let clockToMove = TypeRole(face: .sfMono, size: 20, tracking: 0, color: .text, tabularFigures: true)
    public static let clockWaiting = TypeRole(face: .sfMono, size: 20, tracking: 0, color: .textDim, tabularFigures: true)
    public static let display = TypeRole(face: .newYork, size: 20, tracking: 0, color: .text, tabularFigures: false)
    /// A page's name in its header.
    public static let title = TypeRole(face: .newYork, size: 24, tracking: 0, color: .text, tabularFigures: false)
    /// A container's label, set in capitals.
    public static let section = TypeRole(face: .sfMono, size: 11, tracking: 0.08, color: .textFaint, tabularFigures: true)
}
