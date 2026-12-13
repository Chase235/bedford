import ChessCore

/// A chess position wrapping the vendored library's value type. Standard chess only.
public struct Position: Sendable, Hashable {
    let core: ChessCore.Position

    init(core: ChessCore.Position) {
        self.core = core
    }

    public static let start = Position(core: .standard)

    /// Nil when the text is not a valid standard position, which includes the empty board a blindfold row returns.
    public init?(fen: String) {
        guard let core = try? FENSerializer().validatedPosition(from: fen) else { return nil }
        self.core = core
    }

    public var fen: String { FENSerializer().fen(from: core) }

    public var sideToMove: Side { core.state.turn.side }

    public var fullMoveNumber: Int { core.counter.fullMoves }

    public var halfMoveClock: Int { core.counter.halfMoves }

    public func piece(at square: Square) -> Piece? {
        core.board[square.core]?.piece
    }

    public var pieces: [Square: Piece] {
        var result: [Square: Piece] = [:]
        for (square, piece) in core.board.enumeratedPieces() {
            if let mine = Square(file: square.file, rank: square.rank) { result[mine] = piece.piece }
        }
        return result
    }

    public func legalMoves() -> [Move] {
        game.legalMoves.map(Move.init)
    }

    public func legalMoves(from square: Square) -> [Move] {
        legalMoves().filter { $0.from == square }
    }

    /// The position after `move`, or nil when it is not legal here.
    public func applying(_ move: Move) -> Position? {
        let game = self.game
        let core = move.core
        guard game.legalMoves.contains(core) else { return nil }
        game.apply(move: core)
        return Position(core: game.position)
    }

    public func san(for move: Move) -> String {
        SANSerializer().san(for: move.core, in: game)
    }

    public func move(san: String) -> Move? {
        (try? SANSerializer().move(for: san, in: game)).map(Move.init)
    }

    public var isCheck: Bool { game.isCheck }
    public var isCheckmate: Bool { game.isCheckmate }
    public var isStalemate: Bool { game.isStalemate }

    public var key: PositionKey {
        var placement = [UInt8](repeating: 0, count: 64)
        for (square, piece) in pieces {
            let kind = PieceKind.allCases.firstIndex(of: piece.kind)! + 1
            placement[square.file * 8 + square.rank] = UInt8(kind + (piece.side == .white ? 0 : 6))
        }
        var castling: UInt8 = 0
        for right in core.state.castlingRights {
            switch (right.color.side, right.kind) {
            case (.white, .king): castling |= 1
            case (.white, .queen): castling |= 2
            case (.black, .king): castling |= 4
            case (.black, .queen): castling |= 8
            default: break
            }
        }
        return PositionKey(
            placement: placement, sideToMove: sideToMove, castling: castling,
            enPassantFile: Int8(enPassantTarget?.file ?? -1)
        )
    }

    /// The rook's squares when `move` castles here, else nil.
    public func castlingRookMove(for move: Move) -> (from: Square, to: Square)? {
        guard piece(at: move.from)?.kind == .king, abs(move.to.file - move.from.file) == 2,
              let from = Square(file: move.to.file > move.from.file ? 7 : 0, rank: move.from.rank),
              let to = Square(file: move.to.file > move.from.file ? 5 : 3, rank: move.from.rank)
        else { return nil }
        return (from, to)
    }

    /// The square the taken piece stands on, which is not the destination for en passant. Nil when nothing is taken.
    public func capturedSquare(for move: Move) -> Square? {
        if piece(at: move.to) != nil { return move.to }
        guard piece(at: move.from)?.kind == .pawn, move.from.file != move.to.file else { return nil }
        return Square(file: move.to.file, rank: move.from.rank)
    }

    private var game: Game { Game(position: core) }

    /// The FEN target square when a legal capture onto it exists, which is the only time it counts.
    private var enPassantTarget: Square? {
        guard let target = core.state.enPassant, let square = Square(file: target.file, rank: target.rank) else { return nil }
        let capturable = legalMoves().contains { move in
            move.to == square && move.from.file != square.file && piece(at: move.from)?.kind == .pawn
        }
        return capturable ? square : nil
    }
}

extension Move {
    init(_ core: ChessCore.Move) {
        self.init(
            from: Square(file: core.from.file, rank: core.from.rank)!,
            to: Square(file: core.to.file, rank: core.to.rank)!,
            promotion: core.promotion.map(PieceKind.init)
        )
    }

    var core: ChessCore.Move {
        ChessCore.Move(from: from.core, to: to.core, promotion: promotion.map(\.core))
    }
}

extension Square {
    var core: ChessCore.Square { ChessCore.Square(file: file, rank: rank) }
}

extension PieceKind {
    init(_ core: ChessCore.PieceKind) {
        switch core {
        case .king: self = .king
        case .queen: self = .queen
        case .rook: self = .rook
        case .bishop: self = .bishop
        case .knight: self = .knight
        case .pawn: self = .pawn
        }
    }

    var core: ChessCore.PieceKind {
        switch self {
        case .king: .king
        case .queen: .queen
        case .rook: .rook
        case .bishop: .bishop
        case .knight: .knight
        case .pawn: .pawn
        }
    }
}

extension ChessCore.PieceColor {
    var side: Side { self == .white ? .white : .black }
}

extension ChessCore.Piece {
    var piece: Piece { Piece(kind: PieceKind(kind), side: color.side) }
}
