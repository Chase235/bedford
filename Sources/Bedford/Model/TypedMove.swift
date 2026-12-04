import Foundation
import Rules

/// What typing a move shows: the legal moves that still match, and the move when it is unique (spec/04).
public struct TypedMoveState: Sendable, Hashable {
    public var text: String
    public var matches: [Move]
    public var sans: [String]
    public var unique: Move?

    public static let empty = TypedMoveState(text: "", matches: [], sans: [], unique: nil)

    public var isEmpty: Bool { text.isEmpty }

    /// The status line while typing.
    public var statusLine: String {
        guard !text.isEmpty else { return "" }
        if let unique, let index = matches.firstIndex(of: unique) {
            return "\(sans[index]). Return plays it."
        }
        if matches.isEmpty { return "No legal move starts with \(text). Delete edits it." }
        let list = sans.prefix(6).joined(separator: ", ")
        let more = sans.count > 6 ? ", and \(sans.count - 6) more" : ""
        return "\(text). \(matches.count) moves match: \(list)\(more)."
    }
}

public enum TypedMove {
    private static let pieceLetters = Set("KQRBN")

    private struct Candidate {
        var move: Move
        var san: String
        /// Lower ranks are what the player means when two moves share a form.
        var keys: [(text: String, rank: Int)]
        var castle: Int?
    }

    /// Reads characters typed so far against the legal moves of `position`.
    public static func match(_ typed: String, in position: Position) -> TypedMoveState {
        let cleaned = clean(typed)
        guard !cleaned.isEmpty else { return TypedMoveState(text: typed, matches: [], sans: [], unique: nil) }
        let candidates = position.legalMoves().map { candidate($0, in: position) }

        var hits: [(Candidate, Int)] = []
        if let castles = castlingCount(cleaned) {
            for entry in candidates {
                guard let kind = entry.castle else { continue }
                let exact = kind == 1 ? 2 : 3
                if castles <= exact { hits.append((entry, castles == exact ? 0 : 10)) }
            }
        } else {
            for entry in candidates {
                let fitting = entry.keys.filter { fits(cleaned, $0.text) }
                guard !fitting.isEmpty else { continue }
                let exact = fitting.filter { $0.text.lowercased() == cleaned.lowercased() }.map(\.rank).min()
                hits.append((entry, exact ?? 10))
            }
        }
        let matches = hits.map(\.0)
        let exact = hits.filter { $0.1 < 2 }
        let bestRank = exact.map(\.1).min()
        let top = exact.filter { $0.1 == bestRank }
        let unique: Move?
        if top.count == 1 {
            unique = top[0].0.move
        } else if top.isEmpty, matches.count == 1 {
            unique = matches[0].move
        } else {
            unique = nil
        }
        return TypedMoveState(text: typed, matches: matches.map(\.move), sans: matches.map(\.san), unique: unique)
    }

    private static func clean(_ text: String) -> String {
        text.filter { !" x+#!?=:×".contains($0) }
    }

    private static func castlingCount(_ text: String) -> Int? {
        let body = text.filter { $0 != "-" }
        guard !body.isEmpty, body.allSatisfy({ "oO0".contains($0) }) else { return nil }
        return body.count
    }

    private static func fits(_ typed: String, _ key: String) -> Bool {
        guard let lead = typed.first, let keyLead = key.first else { return false }
        if pieceLetters.contains(lead) {
            return keyLead == lead && key.dropFirst().lowercased().hasPrefix(typed.dropFirst().lowercased())
        }
        return !pieceLetters.contains(keyLead) && key.lowercased().hasPrefix(typed.lowercased())
    }

    private static func candidate(_ move: Move, in position: Position) -> Candidate {
        let san = position.san(for: move)
        var keys: [(String, Int)] = [(move.uci.lowercased(), 0)]
        var castle: Int?
        if let piece = position.piece(at: move.from), piece.kind == .king, abs(move.to.file - move.from.file) == 2 {
            castle = move.to.file > move.from.file ? 1 : 2
        } else {
            keys.append((san.filter { !"x+#=".contains($0) }, 0))
            keys.append((short(move, piece: position.piece(at: move.from)), 1))
        }
        return Candidate(move: move, san: san, keys: keys, castle: castle)
    }

    private static func short(_ move: Move, piece: Piece?) -> String {
        let letter: String
        switch piece?.kind {
        case .king?: letter = "K"
        case .queen?: letter = "Q"
        case .rook?: letter = "R"
        case .bishop?: letter = "B"
        case .knight?: letter = "N"
        default: letter = ""
        }
        let promotion = move.promotion.map { String(move.uciPromotionLetter($0)).uppercased() } ?? ""
        return letter + move.to.name + promotion
    }
}

private extension Move {
    func uciPromotionLetter(_ kind: PieceKind) -> Character {
        switch kind {
        case .queen: "q"
        case .rook: "r"
        case .bishop: "b"
        default: "n"
        }
    }
}
