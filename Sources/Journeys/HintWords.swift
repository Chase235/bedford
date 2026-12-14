import Review
import Rules

/// The five hint lines, as Chase approved them in the playful pass (state/2026-12-12-hint-words.md).
/// Every piece, square and move comes from the puzzle's own line and fact sheet.
public enum HintWords {
    /// The rung's line for the solver's move at the given ply of the puzzle's line. Odd plies are the solver's.
    public static func line(_ rung: Rung, puzzle: Puzzle, ply: Int, theme: String) -> String? {
        let record = puzzle.record
        guard ply < record.moves.count else { return nil }
        let before = record.positions[ply]
        let rest = record.moves[ply...].map(\.move)
        guard let sheet = FactSheet(before: before, line: Array(rest)) else { return nil }
        switch rung {
        case .look:
            return look(sheet)
        case .idea:
            guard let name = ThemeNames.inSentence(theme) else { return nil }
            return "There's \(FactSheet.article(name))\(name) in here somewhere."
        case .piece:
            guard let piece = before.pieces[sheet.move.from] else { return nil }
            return "Pick up the \(piece.kind.rawValue) on \(sheet.move.from.name)."
        case .move:
            return "Play \(sheet.san)."
        case .line:
            let sans = record.moves[ply...].map(\.san).joined(separator: ", ")
            return [sans + ".", reason(sheet)].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// The one fact that best says why the move at this ply works.
    public static func reason(puzzle: Puzzle, ply: Int) -> String? {
        let record = puzzle.record
        guard ply < record.moves.count,
            let sheet = FactSheet(before: record.positions[ply], line: record.moves[ply...].map(\.move))
        else { return nil }
        return reason(sheet)
    }

    static func reason(_ sheet: FactSheet) -> String? {
        sheet.claims.filter { isAbout($0, sheet) }.sorted { rank($0) < rank($1) }.lazy.compactMap { claim -> String? in
            if case .theme = claim { return nil }
            return sheet.sentence(claim)
        }.first
    }

    /// A reason speaks of the move played: a pin the moved piece makes, a loose piece on the other side.
    /// The sheet also records pins and loose pieces elsewhere on the board, which explain nothing about this move.
    static func isAbout(_ claim: Claim, _ sheet: FactSheet) -> Bool {
        switch claim {
        case .pin(let pinner, _, _): pinner.square == sheet.move.to
        case .undefended(let piece): piece.side != sheet.mover
        default: true
        }
    }

    /// The task above the board. Inside a step it names the step's idea, so a fork drill asks for the fork even when
    /// the fork ends in mate. With no theme, as in placement and review, it names only the side: the prize is the
    /// thing being tested.
    public static func mission(_ puzzle: Puzzle, theme: String?) -> String {
        let side = puzzle.solver == .white ? "White" : "Black"
        guard let theme, let idea = ask(theme) else { return "\(side) to move. Take what the position gives." }
        return "\(side) to move. Find \(idea)."
    }

    /// What a step asks for, by its theme. Endgame themes name the aim, since "the rook endgame" is already on the board.
    static func ask(_ theme: String) -> String? {
        switch theme {
        case "mateIn1": return "mate in one"
        case "mateIn2": return "mate in two"
        case "rookEndgame", "pawnEndgame", "endgame": return "the winning plan"
        case "promotion", "advancedPawn": return "the road to a new queen"
        default:
            guard let name = ThemeNames.inSentence(theme) else { return nil }
            return name.contains("’s") || name.contains("'s") ? name : "the " + name
        }
    }

    /// The fact that best says why the line works: the tactic first, the plain check last.
    static func rank(_ claim: Claim) -> Int {
        switch claim {
        case .mate: 0
        case .fork: 1
        case .pin: 2
        case .captures: 3
        case .undefended: 4
        case .check: 5
        case .theme: 6
        }
    }

    /// Where to look, chosen from what the move does: a check, a loose piece, the king, a pawn.
    static func look(_ sheet: FactSheet) -> String {
        if sheet.claims.contains(where: { if case .check = $0 { true } else if case .mate = $0 { true } else { false } }) {
            return "What checks do you have?"
        }
        let foe = sheet.mover.opposite
        if sheet.claims.contains(where: { if case .undefended(let p) = $0 { p.side == foe } else { false } })
            || sheet.claims.contains(where: { if case .captures = $0 { true } else { false } }) {
            return "What's undefended?"
        }
        switch sheet.before.pieces[sheet.move.from]?.kind {
        case .king: return "Where can the king go?"
        case .pawn: return "Which pawn can run?"
        default: return "What's undefended?"
        }
    }
}
