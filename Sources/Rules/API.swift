/// One of the two sides.
public enum Side: String, Sendable, Hashable, CaseIterable {
    case white, black

    public var opposite: Side { self == .white ? .black : .white }
}

/// The six kinds of piece. Raw values are names because the sprite contract keys pieces by them.
public enum PieceKind: String, Sendable, Hashable, CaseIterable {
    case king, queen, rook, bishop, knight, pawn
}

/// A piece of one kind on one side.
public struct Piece: Sendable, Hashable {
    public var kind: PieceKind
    public var side: Side

    public init(kind: PieceKind, side: Side) {
        self.kind = kind
        self.side = side
    }
}

/// One of the 64 squares. File 0 is a, rank 0 is the first rank.
public struct Square: Sendable, Hashable {
    public let file: Int
    public let rank: Int

    public init?(file: Int, rank: Int) {
        guard (0...7).contains(file), (0...7).contains(rank) else { return nil }
        self.file = file
        self.rank = rank
    }

    public init?(name: String) {
        let letters = Array("abcdefgh"), digits = Array("12345678")
        let chars = Array(name)
        guard chars.count == 2, let file = letters.firstIndex(of: chars[0]), let rank = digits.firstIndex(of: chars[1])
        else { return nil }
        self.init(file: file, rank: rank)
    }

    public var name: String {
        String(Array("abcdefgh")[file]) + String(rank + 1)
    }

    public static let all: [Square] = (0..<8).flatMap { file in
        (0..<8).map { rank in Square(file: file, rank: rank)! }
    }
}

/// A move as coordinates. A position decides whether it is legal.
public struct Move: Sendable, Hashable {
    public let from: Square
    public let to: Square
    public let promotion: PieceKind?

    public init(from: Square, to: Square, promotion: PieceKind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }

    /// Parses "e2e4" or "e7e8q". The promotion letter is q, r, b or n in lower case.
    public init?(uci: String) {
        guard uci.count == 4 || uci.count == 5,
              let from = Square(name: String(uci.prefix(2))),
              let to = Square(name: String(uci.dropFirst(2).prefix(2)))
        else { return nil }
        var promotion: PieceKind?
        if uci.count == 5 {
            guard let kind = Move.promotionLetters.first(where: { $0.value == uci.last })?.key else { return nil }
            promotion = kind
        }
        self.init(from: from, to: to, promotion: promotion)
    }

    public var uci: String {
        from.name + to.name + (promotion.flatMap { Move.promotionLetters[$0] }.map(String.init) ?? "")
    }

    private static let promotionLetters: [PieceKind: Character] = [
        .queen: "q", .rook: "r", .bishop: "b", .knight: "n",
    ]
}

/// The lock's definition of a position (spec/08): pieces on squares, side to move, castling rights, and the en
/// passant square only when a capture there is legal. Move counters are not part of it.
public struct PositionKey: Sendable, Hashable {
    let placement: [UInt8]
    let sideToMove: Side
    let castling: UInt8
    let enPassantFile: Int8
}

/// Reads coordinate moves from servers and engines.
public enum UCI {
    /// The squares a finished move left and reached, from its text and the position after it. Castling is read in
    /// both forms, the king's two-square step and the king onto its own rook, and comes back as the king's step,
    /// so a board tints the squares the king used. Nil when the text is not a move.
    public static func squares(of text: String, after position: Position) -> (from: Square, to: Square)? {
        guard let move = Move(uci: text) else { return nil }
        let mover = position.sideToMove.opposite
        let rank = move.from.rank
        if move.from.file == 4, move.from.rank == move.to.rank, move.promotion == nil,
           move.to.file == 0 || move.to.file == 7,
           let target = Square(file: move.to.file == 7 ? 6 : 2, rank: rank),
           let inner = Square(file: move.to.file == 7 ? 5 : 3, rank: rank),
           position.piece(at: target) == Piece(kind: .king, side: mover),
           position.piece(at: inner) == Piece(kind: .rook, side: mover),
           position.piece(at: move.from) == nil, position.piece(at: move.to) == nil {
            return (move.from, target)
        }
        return (move.from, move.to)
    }

    /// The legal move `text` names in `position`, or nil. Castling is accepted as the king's two-square step
    /// or as the king onto its own rook, and comes back as the two-square step. A promotion without a letter is a queen.
    public static func normalize(_ text: String, in position: Position) -> Move? {
        guard let move = Move(uci: text) else { return nil }
        let legal = position.legalMoves()
        if legal.contains(move) { return move }
        if move.promotion == nil {
            let queen = Move(from: move.from, to: move.to, promotion: .queen)
            if legal.contains(queen) { return queen }
        }
        if let king = position.piece(at: move.from), king.kind == .king,
           let rook = position.piece(at: move.to), rook.kind == .rook, rook.side == king.side,
           move.from.rank == move.to.rank, move.promotion == nil,
           let target = Square(file: move.to.file > move.from.file ? 6 : 2, rank: move.from.rank) {
            let castle = Move(from: move.from, to: target)
            if legal.contains(castle) { return castle }
        }
        return nil
    }
}
