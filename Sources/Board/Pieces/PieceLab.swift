import Synchronization
import CoreGraphics
import Design
import Rules

// The sprite contract from the prototype's PieceLab, names kept. PieceKind comes from Rules, which has the same cases.

public enum PieceSide: String, CaseIterable, Sendable { case light, dark }

extension PieceSide {
    public init(_ side: Side) {
        self = side == .white ? .light : .dark
    }
}

public struct SpriteRequest: Sendable, Hashable {
    public var square: Double
    /// Backing scale of the display, 1 or 2.
    public var scale: Double
    /// White pieces in place of the theme's light, for Increase Contrast.
    public var increasedContrast: Bool
    public var theme: BoardTheme
    public var pieceSet: PieceSet

    public init(
        square: Double, scale: Double, increasedContrast: Bool = false, theme: BoardTheme = .green, pieceSet: PieceSet = .bedford
    ) {
        self.square = square
        self.scale = scale
        self.increasedContrast = increasedContrast
        self.theme = theme
        self.pieceSet = pieceSet
    }
}

public struct Sprite: @unchecked Sendable {
    public let image: CGImage
    public let size: CGSize
    /// The center of the piece's base on the board plane, in points from the sprite's top left.
    public let foot: CGPoint

    public init(image: CGImage, size: CGSize, foot: CGPoint) {
        self.image = image
        self.size = size
        self.foot = foot
    }
}

extension SpriteRequest {
    /// The same sprites at the lifted piece's scale, so the board can show a held piece at full sharpness.
    var lifted: SpriteRequest {
        var request = self
        request.scale *= Double(Lift.lifted.scale)
        return request
    }
}

public struct SpriteSet: Sendable {
    public let request: SpriteRequest
    var pieces: [String: Sprite]
    var contacts: [PieceKind: Sprite]
    var casts: [PieceKind: Sprite]

    init(request: SpriteRequest, pieces: [String: Sprite], contacts: [PieceKind: Sprite], casts: [PieceKind: Sprite]) {
        self.request = request
        self.pieces = pieces
        self.contacts = contacts
        self.casts = casts
    }

    public func piece(_ kind: PieceKind, _ side: PieceSide) -> Sprite { pieces["\(kind.rawValue).\(side.rawValue)"]! }
    /// A tight dark shape under the base. The board fades it out as the piece lifts.
    public func contactShadow(_ kind: PieceKind) -> Sprite { contacts[kind]! }
    /// The soft shadow at its resting size. The board offsets, scales and fades it as the piece lifts.
    public func castShadow(_ kind: PieceKind) -> Sprite { casts[kind]! }
}

public enum PieceLab {
    /// Renders every sprite for one square size. Slow and synchronous, so call it off the main thread.
    /// A square under `PieceRenderer.contourFloor` points gets body and ring with no mane.
    public static func render(_ request: SpriteRequest) -> SpriteSet {
        PieceRenderer.render(request)
    }

    /// The same sprites, rendered once per request for the run. A sprite set is never changed after it is made.
    public static func renderShared(_ request: SpriteRequest) -> SpriteSet {
        if let known = shared.withLock({ $0[request] }) { return known }
        let made = render(request)
        shared.withLock { $0[request] = made }
        return made
    }

    private static let shared = Mutex<[SpriteRequest: SpriteSet]>([:])

    /// A small piece as one flat silhouette in `color`, for sizes of 12 to 24 points: body and ring in one fill, with
    /// no mane and no shadow. The image is `points` square and holds the piece on its bottom edge, so a king
    /// fills it and a pawn stands lower. Every piece shares one scale, so their sizes keep their order.
    public static func silhouette(_ kind: PieceKind, color: SRGB, points: Double, scale: Double, pieceSet: PieceSet = .bedford) -> CGImage {
        PieceRenderer.silhouette(kind, color: color, points: points, scale: scale, pieceSet: pieceSet)
    }
}

/// The two piece sets Settings offers. Bedford is the default.
public enum PieceSet: String, CaseIterable, Sendable {
    case bedford, classic

    /// Reads a stored choice, including "nymzo", this set's name before 3 December 2026.
    public init?(stored raw: String) {
        self.init(rawValue: raw == "nymzo" ? "bedford" : raw)
    }

    public var name: String {
        switch self {
        case .bedford: "Bedford"
        case .classic: "Classic"
        }
    }
}
