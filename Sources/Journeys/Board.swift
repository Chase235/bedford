import Rules

/// Attack geometry over a position's pieces. An attack counts whether or not the attacker is pinned,
/// which is how a teacher reads "attacked" and "defended".
enum Board {
    static func value(_ kind: PieceKind) -> Int {
        switch kind {
        case .pawn: 1
        case .knight, .bishop: 3
        case .rook: 5
        case .queen: 9
        case .king: 100
        }
    }

    static let knightSteps = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
    static let kingSteps = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
    static let straight = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    static let diagonal = [(1, 1), (1, -1), (-1, 1), (-1, -1)]

    static func rays(_ kind: PieceKind) -> [(Int, Int)] {
        switch kind {
        case .bishop: diagonal
        case .rook: straight
        case .queen: straight + diagonal
        default: []
        }
    }

    /// Squares the piece on `from` attacks. A ray stops at the first piece of either side, which it includes.
    static func attacks(from: Square, _ piece: Piece, _ pieces: [Square: Piece]) -> [Square] {
        func at(_ df: Int, _ dr: Int) -> Square? { Square(file: from.file + df, rank: from.rank + dr) }
        switch piece.kind {
        case .pawn:
            let dr = piece.side == .white ? 1 : -1
            return [at(-1, dr), at(1, dr)].compactMap { $0 }
        case .knight: return knightSteps.compactMap { at($0.0, $0.1) }
        case .king: return kingSteps.compactMap { at($0.0, $0.1) }
        default:
            var out: [Square] = []
            for (df, dr) in rays(piece.kind) {
                var step = 1
                while let s = at(df * step, dr * step) {
                    out.append(s)
                    if pieces[s] != nil { break }
                    step += 1
                }
            }
            return out
        }
    }

    /// Squares of `side`'s pieces that attack `target`.
    static func attackers(of target: Square, by side: Side, _ pieces: [Square: Piece]) -> [Square] {
        pieces.filter { $0.value.side == side && attacks(from: $0.key, $0.value, pieces).contains(target) }
            .map(\.key).sorted(by: order)
    }

    static func order(_ a: Square, _ b: Square) -> Bool { a.rank == b.rank ? a.file < b.file : a.rank < b.rank }
}
