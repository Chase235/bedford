/// The position a move was played from, read back from the position it made. The games list uses it to play the
/// opponent's last move again without asking Lichess for the game.
public enum Unmake {
    /// Exact for a move that took nothing: the piece goes back, a promoted piece becomes a pawn, a castling rook
    /// goes home. Nil for a capture, because the position after it no longer holds the piece that was taken.
    public static func before(_ after: Position, lastMove text: String) -> Position? {
        guard let move = move(text, after: after), let mover = after.piece(at: move.to),
            mover.side == after.sideToMove.opposite
        else { return nil }
        let wasPawn = move.promotion != nil || mover.kind == .pawn
        // The halfmove clock goes to zero on a pawn move or a capture, so a piece move that left it above zero took nothing.
        let took = wasPawn ? move.from.file != move.to.file : after.halfMoveClock == 0
        guard !took else { return nil }
        var pieces = after.pieces
        pieces[move.to] = nil
        pieces[move.from] = wasPawn ? Piece(kind: .pawn, side: mover.side) : mover
        var castling = "-"
        if mover.kind == .king, abs(move.to.file - move.from.file) == 2 {
            let short = move.to.file > move.from.file
            guard let rookFrom = Square(file: short ? 7 : 0, rank: move.from.rank),
                let rookTo = Square(file: short ? 5 : 3, rank: move.from.rank),
                pieces[rookTo] == Piece(kind: .rook, side: mover.side)
            else { return nil }
            pieces[rookTo] = nil
            pieces[rookFrom] = Piece(kind: .rook, side: mover.side)
            castling = short ? "K" : "Q"
            if mover.side == .black { castling = castling.lowercased() }
        }
        let fullMove = max(1, after.fullMoveNumber - (mover.side == .black ? 1 : 0))
        guard let before = Position(fen: fen(pieces, toMove: mover.side, castling: castling, fullMove: fullMove)),
            before.applying(move)?.pieces == after.pieces
        else { return nil }
        return before
    }

    /// The same position found from earlier in the game, for a capture. `sans` may stop short of the last move: Lichess
    /// holds back the last three plies of a game in progress. The plies between are searched for every line that,
    /// followed by the last move, reaches `after`. Nil unless every such line agrees on the position before it.
    public static func before(_ after: Position, lastMove text: String, start: Position, sans: [String]) -> Position? {
        if let plain = before(after, lastMove: text) { return plain }
        guard let move = move(text, after: after) else { return nil }
        var earlier = start
        for san in sans {
            if plies(earlier) == plies(after) - 1 { break }
            guard let next = earlier.move(san: san).flatMap(earlier.applying) else { return nil }
            earlier = next
        }
        let hidden = plies(after) - plies(earlier) - 1
        guard (0...3).contains(hidden) else { return nil }
        var found: Position?
        var split = false
        func walk(_ position: Position, _ depth: Int) {
            guard !split else { return }
            if depth == 0 {
                guard position.sideToMove != after.sideToMove, let reached = position.applying(move),
                    reached.pieces == after.pieces
                else { return }
                if let found, found.pieces != position.pieces { split = true } else if found == nil { found = position }
                return
            }
            for next in position.legalMoves() {
                if let child = position.applying(next) { walk(child, depth - 1) }
            }
        }
        walk(earlier, hidden)
        return split ? nil : found
    }

    private static func move(_ text: String, after: Position) -> Move? {
        guard let squares = UCI.squares(of: text, after: after) else { return nil }
        return Move(from: squares.from, to: squares.to, promotion: Move(uci: text)?.promotion)
    }

    private static func plies(_ position: Position) -> Int {
        (position.fullMoveNumber - 1) * 2 + (position.sideToMove == .black ? 1 : 0)
    }

    private static func fen(_ pieces: [Square: Piece], toMove side: Side, castling: String, fullMove: Int) -> String {
        let letters: [PieceKind: Character] = [.pawn: "p", .knight: "n", .bishop: "b", .rook: "r", .queen: "q", .king: "k"]
        var rows: [String] = []
        for rank in (0..<8).reversed() {
            var row = "", empty = 0
            for file in 0..<8 {
                guard let square = Square(file: file, rank: rank), let piece = pieces[square], let letter = letters[piece.kind]
                else {
                    empty += 1
                    continue
                }
                if empty > 0 { row += String(empty) }
                empty = 0
                row.append(piece.side == .white ? Character(letter.uppercased()) : letter)
            }
            if empty > 0 { row += String(empty) }
            rows.append(row)
        }
        return rows.joined(separator: "/") + " \(side == .white ? "w" : "b") \(castling) - 0 \(fullMove)"
    }
}
