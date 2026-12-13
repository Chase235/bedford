import Fathom
import Foundation
import Rules

/// What the side to move gets with perfect play. A win the fifty-move rule would turn into a draw counts as a draw.
public enum Outcome: Int, Sendable, Hashable, Comparable {
    case loss = -1, draw = 0, win = 1

    public var flipped: Outcome { Outcome(rawValue: -rawValue)! }
    public static func < (a: Outcome, b: Outcome) -> Bool { a.rawValue < b.rawValue }
}

/// The bundled Syzygy endgame tables, read through Fathom: king and queen, king and rook, king and pawn, two rooks,
/// rook against rook or pawn, and rook and pawn against rook with the four-piece tables its captures lead to.
public enum Tablebase {
    private static let ready: Bool = {
        guard let folder = Bundle.module.url(forResource: "Tables", withExtension: nil) else { return false }
        return tb_init(folder.path)
    }()

    public static var isReady: Bool { ready }

    /// The result for the side to move, or nil when no bundled table covers the position.
    public static func outcome(_ position: Position) -> Outcome? {
        if position.isCheckmate { return .loss }
        if position.isStalemate { return .draw }
        guard ready, let b = Bitboards(position) else { return nil }
        let result = tb_probe_wdl_impl(b.white, b.black, b.kings, b.queens, b.rooks, b.bishops, b.knights, b.pawns, b.ep, b.turn)
        guard result != 0xFFFF_FFFF else { return nil }
        switch result {
        case 4: return .win
        case 0: return .loss
        default: return .draw
        }
    }

    /// Plies to the next capture or pawn move with perfect play, signed for the side to move: positive when winning.
    public static func dtz(_ position: Position) -> Int? {
        if position.isCheckmate || position.isStalemate { return 0 }
        guard ready, let b = Bitboards(position) else { return nil }
        var success: Int32 = 0
        let value = tb_probe_dtz_impl(b.white, b.black, b.kings, b.queens, b.rooks, b.bishops, b.knights, b.pawns, b.ep, b.turn, &success)
        return success == 0 ? nil : Int(value)
    }

    private struct Bitboards {
        var white: UInt64 = 0, black: UInt64 = 0
        var kings: UInt64 = 0, queens: UInt64 = 0, rooks: UInt64 = 0, bishops: UInt64 = 0, knights: UInt64 = 0, pawns: UInt64 = 0
        var ep: UInt32 = 0
        var turn: Bool

        init?(_ position: Position) {
            let pieces = position.pieces
            guard pieces.count <= 5 else { return nil }
            let fields = position.fen.split(separator: " ")
            guard fields.count >= 4, fields[2] == "-" else { return nil }
            turn = position.sideToMove == .white
            if fields[3] != "-", let square = Square(name: String(fields[3])) { ep = UInt32(square.rank * 8 + square.file) }
            for (square, piece) in pieces {
                let bit = UInt64(1) << UInt64(square.rank * 8 + square.file)
                if piece.side == .white { white |= bit } else { black |= bit }
                switch piece.kind {
                case .king: kings |= bit
                case .queen: queens |= bit
                case .rook: rooks |= bit
                case .bishop: bishops |= bit
                case .knight: knights |= bit
                case .pawn: pawns |= bit
                }
            }
        }
    }
}
