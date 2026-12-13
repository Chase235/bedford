import Foundation
import Review
import Rules

/// A fork the player could have played in a finished game and did not. The line is the opponent's move before it,
/// the fork, the opponent's best answer and the capture that wins, as a puzzle's line is.
public struct MissedFork: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let game: String
    /// The position before the opponent's move.
    public let fen: String
    public let moves: [String]

    public init(id: String, game: String, fen: String, moves: [String]) {
        self.id = id
        self.game = game
        self.fen = fen
        self.moves = moves
    }

    public func puzzle() -> Puzzle? {
        try? Puzzle(id: id, rating: 1500, deviation: 350, themes: ["fork"], fen: fen, moves: moves)
    }

    /// The position the player faces, after the opponent's move.
    public var facing: Position? {
        guard let start = Position(fen: fen), let first = moves.first,
            let move = start.legalMoves().first(where: { $0.uci == first })
        else { return nil }
        return start.applying(move)
    }
}

/// Reads a finished game for forks the player walked past. There is no engine on the iPhone, so a fork is proved
/// by a short search instead: after the fork, every answer the opponent has still loses at least two points of
/// material once the captures settle, and the move actually played did not win the same.
public enum ForkFinder {
    static let margin = 2
    static let decided = 5

    public static func missed(game: String, sans: [String], player: Side, from start: Position = Position(fen: initialFEN)!) -> [MissedFork] {
        var positions = [start]
        var played: [Move] = []
        for san in sans {
            guard let position = positions.last, let move = position.move(san: san), let next = position.applying(move) else { break }
            played.append(move)
            positions.append(next)
        }
        var found: [MissedFork] = []
        for ply in played.indices where ply > 0 && positions[ply].sideToMove == player {
            let position = positions[ply]
            guard abs(balance(position, for: player)) < decided,
                let fork = best(in: position, besides: played[ply])
            else { continue }
            let line = [played[ply - 1], fork.move, fork.reply, fork.win].map(\.uci)
            found.append(MissedFork(id: "own-\(game)-\(ply)", game: game, fen: positions[ply - 1].fen, moves: line))
        }
        return found
    }

    public static let initialFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    struct Found {
        let move: Move
        let reply: Move
        let win: Move
    }

    /// The fork that wins the most here, if it wins at least the margin and the move played did not come close.
    static func best(in position: Position, besides played: Move) -> Found? {
        let side = position.sideToMove
        let now = balance(position, for: side)
        var best: (found: Found, value: Int)?
        for move in position.legalMoves() where move != played {
            guard let after = position.applying(move), !after.isCheckmate,
                forked(after: after, move: move, side: side) != nil
            else { continue }
            guard let (value, reply, win) = worstCase(after: after, side: side), let win,
                value - now >= margin, value > best?.value ?? .min
            else { continue }
            best = (Found(move: move, reply: reply, win: win), value)
        }
        guard let best, let after = position.applying(played), !after.isCheckmate else { return nil }
        let playedValue = worstCase(after: after, side: side)?.value ?? now
        return best.value - playedValue >= margin ? best.found : nil
    }

    /// The material balance for `side` after the opponent's best answer and the captures that follow, with that
    /// answer and the move that starts the winning captures.
    static func worstCase(after: Position, side: Side) -> (value: Int, reply: Move, win: Move?)? {
        var worst: (value: Int, reply: Move, win: Move?)?
        for reply in after.legalMoves() {
            guard let child = after.applying(reply) else { continue }
            var value = child.isCheckmate ? -100 : child.isCheck ? -1000 : balance(child, for: side)
            var win: Move?
            for move in child.isCheck ? child.legalMoves() : captures(child) {
                guard let next = child.applying(move) else { continue }
                let score = -quiesce(next, depth: 5)
                if score > value { value = score; win = move }
            }
            if worst == nil || value < worst!.value { worst = (value, reply, win) }
        }
        return worst
    }

    /// Material for the side to move once the captures settle. Out of check it may stand pat; in check it must answer.
    static func quiesce(_ position: Position, depth: Int, alpha: Int = -1000, beta: Int = 1000) -> Int {
        if position.isCheckmate { return -100 }
        let inCheck = position.isCheck
        var alpha = alpha
        if !inCheck {
            alpha = max(alpha, balance(position, for: position.sideToMove))
            if alpha >= beta || depth <= 0 { return alpha }
        } else if depth <= 0 {
            return balance(position, for: position.sideToMove)
        }
        for move in inCheck ? position.legalMoves() : captures(position) {
            guard let next = position.applying(move) else { continue }
            let score = -quiesce(next, depth: depth - 1, alpha: -beta, beta: -alpha)
            if score >= beta { return score }
            alpha = max(alpha, score)
        }
        return alpha
    }

    static func captures(_ position: Position) -> [Move] {
        position.legalMoves().filter { position.capturedSquare(for: $0) != nil || $0.promotion == .queen }
    }

    static func balance(_ position: Position, for side: Side) -> Int {
        position.pieces.values.reduce(0) { total, piece in
            guard piece.kind != .king else { return total }
            return total + (piece.side == side ? Board.value(piece.kind) : -Board.value(piece.kind))
        }
    }

    /// Forks that would be served now. One within two plies of a game in progress, either way, is held back.
    /// Games come as board placements, the first field of a FEN, and are read with either side to move.
    public static func held(_ forks: [MissedFork], near placements: [String]) -> Set<String> {
        guard !placements.isEmpty else { return [] }
        let near = Set(placements.flatMap { placement in
            ["w", "b"].compactMap { Position(fen: placement + " " + $0 + " - - 0 1") }.flatMap { around($0) }
        })
        return Set(forks.filter { fork in
            guard let facing = fork.facing else { return false }
            return !near.isDisjoint(with: around(facing))
        }.map(\.id))
    }

    /// A position's placement and the placements of every position up to two plies on.
    static func around(_ position: Position) -> Set<Substring> {
        func placement(_ p: Position) -> Substring { p.fen.split(separator: " ").first ?? "" }
        var keys: Set<Substring> = [placement(position)]
        for move in position.legalMoves() {
            guard let child = position.applying(move) else { continue }
            keys.insert(placement(child))
            for reply in child.legalMoves() {
                if let grandchild = child.applying(reply) { keys.insert(placement(grandchild)) }
            }
        }
        return keys
    }

    /// One finished game as the scan reads it: its moves in SAN and the side the player had.
    public struct Game: Sendable {
        public let id: String
        public let sans: [String]
        public let player: Side

        public init(id: String, sans: [String], player: Side) {
            self.id = id
            self.sans = sans
            self.player = player
        }
    }

    public static func scan(_ games: [Game]) -> [MissedFork] {
        games.flatMap { missed(game: $0.id, sans: $0.sans, player: $0.player) }
    }

    /// The squares a moved piece forks: two or more enemy pieces it attacks that are the king, worth more than it,
    /// or unguarded. The same reading as the fork claim in a fact sheet.
    static func forked(after: Position, move: Move, side: Side) -> Set<Square>? {
        let now = after.pieces
        guard let moved = now[move.to] else { return nil }
        let mine = Board.value(moved.kind)
        let targets = Board.attacks(from: move.to, moved, now).filter { square in
            guard let piece = now[square], piece.side != side else { return false }
            return piece.kind == .king || Board.value(piece.kind) > mine || Board.attackers(of: square, by: side.opposite, now).isEmpty
        }
        return targets.count >= 2 ? Set(targets) : nil
    }
}
