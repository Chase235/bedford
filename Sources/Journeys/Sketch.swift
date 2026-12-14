import Rules

/// A coach's pencil note over one move of a game: a few strokes and a word or two. Every note restates a fact
/// the FactSheet found in the move itself, so it reads the game and never weighs it.
public struct SketchNote: Sendable, Hashable {
    public enum Mark: Sendable, Hashable {
        case arrow(Square, Square)
        case ring(Square)
    }

    public let marks: [Mark]
    public let words: String
    /// The square the words are written beside.
    public let near: Square
    /// Higher notes may cut in on a note still being read.
    public let weight: Int
}

public enum Sketch {
    /// One note per ply that earned one, keyed by the ply the move makes (the first move is ply 1).
    public static func notes(for record: GameRecord) -> [Int: SketchNote] {
        var out: [Int: SketchNote] = [:]
        for (index, recorded) in record.moves.enumerated() {
            if let note = note(before: record.positions[index], move: recorded.move, ply: index + 1) { out[index + 1] = note }
        }
        return out
    }

    static func note(before: Position, move: Move, ply: Int) -> SketchNote? {
        guard let sheet = FactSheet(before: before, line: [move]) else { return nil }
        let arrow = SketchNote.Mark.arrow(move.from, move.to)
        let king = sheet.after.pieces.first { $0.value.kind == .king && $0.value.side == sheet.mover.opposite }?.key

        if sheet.claims.contains(.mate), let king {
            return SketchNote(marks: [arrow, .ring(king)], words: "and that is mate", near: king, weight: 6)
        }
        if let promoted = move.promotion {
            return SketchNote(marks: [arrow, .ring(move.to)], words: "a new \(name(promoted))", near: move.to, weight: 5)
        }
        for claim in sheet.claims {
            if case .fork(let attacker, let targets) = claim {
                let lines = targets.map { SketchNote.Mark.arrow(attacker.square, $0.square) }
                return SketchNote(marks: lines + targets.map { .ring($0.square) }, words: "fork", near: attacker.square, weight: 4)
            }
        }
        for claim in sheet.claims {
            if case .pin(let pinner, let pinned, let behind) = claim, pinner.square == move.to {
                return SketchNote(
                    marks: [.arrow(pinner.square, behind.square), .ring(pinned.square)], words: "pinned", near: pinned.square,
                    weight: 3)
            }
        }
        if sheet.claims.contains(.check), let king {
            return SketchNote(marks: [arrow, .ring(king)], words: "check", near: king, weight: 3)
        }
        for claim in sheet.claims {
            if case .captures(let taken) = claim, taken.kind != .pawn {
                return SketchNote(marks: [arrow], words: "takes the \(name(taken.kind))", near: move.to, weight: 2)
            }
        }
        if let piece = before.piece(at: move.from), piece.kind == .king, abs(move.to.file - move.from.file) == 2 {
            return SketchNote(marks: [arrow], words: "king tucked away", near: move.to, weight: 2)
        }
        if ply <= 4, let piece = before.piece(at: move.from), piece.kind == .pawn, (2...5).contains(move.to.file),
            (3...4).contains(move.to.rank)
        {
            return SketchNote(marks: [arrow], words: "a claim on the center", near: move.to, weight: 1)
        }
        return nil
    }

    static func name(_ kind: PieceKind) -> String {
        switch kind {
        case .pawn: "pawn"
        case .knight: "knight"
        case .bishop: "bishop"
        case .rook: "rook"
        case .queen: "queen"
        case .king: "king"
        }
    }
}
