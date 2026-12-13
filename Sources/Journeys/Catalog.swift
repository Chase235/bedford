import Review
import Rules

/// The parts a step can run, in the order they run.
public enum Part: String, Sendable, Hashable, Codable {
    case concept, guided, drill, stretch, mix, goal
}

/// Narrows a step's themed puzzles to the ones that show its one idea, read from the fact sheet.
public enum StepFilter: Sendable, Hashable {
    /// The solver's first move forks with this piece. A pawn fork needs two targets that are not pawns.
    case forkBy(PieceKind)
    /// The solver's first move forks, and the king is a target.
    case forkWithCheck
    /// A capture or check comes first, and the fork follows on a later move.
    case forkAfterFirstMove
    /// The first move takes a piece, not a pawn, that nobody guards. No mate.
    case winsLoose
    /// The first move takes a guarded piece, not a pawn, with more attackers on it than defenders. No mate.
    case winsOutnumbered
    /// The first move takes a piece with a cheaper one: a guarded piece, or any piece a pawn takes. No mate.
    case winsByCheaper
    /// Their move went after something, and the first move takes the piece they just moved. No mate.
    case punishesTheirMove
    /// Any of the step's themes, but no mate.
    case noMate
    /// Only rooks and queens give the solver's checks, and the line ends in mate with the king on an edge.
    case ladder
    /// Kings and pawns only, and the solver makes a queen.
    case pawnRace
    /// Kings, rooks and pawns only, and after the first move a rook stands behind a passed pawn. No mate.
    case rookBehindPassedPawn

    public func matches(_ puzzle: Puzzle) -> Bool {
        let moves = puzzle.record.moves.map(\.move)
        guard moves.count >= 2 else { return false }
        var positions = [puzzle.record.start]
        for move in moves {
            guard let next = positions.last!.applying(move) else { return false }
            positions.append(next)
        }
        func sheet(_ ply: Int) -> FactSheet? { FactSheet(before: positions[ply], line: Array(moves[ply...])) }
        func fork(_ ply: Int) -> (PieceAt, [PieceAt])? {
            guard let s = sheet(ply) else { return nil }
            for case let .fork(attacker, targets) in s.claims { return (attacker, targets) }
            return nil
        }
        switch self {
        case .forkBy(let kind):
            guard let (attacker, targets) = fork(1), attacker.kind == kind else { return false }
            return kind != .pawn || targets.filter { $0.kind != .pawn }.count >= 2
        case .forkWithCheck:
            return fork(1)?.1.contains { $0.kind == .king } == true
        case .forkAfterFirstMove:
            guard fork(1) == nil, let first = sheet(1),
                first.claims.contains(where: { switch $0 { case .captures, .check: true; default: false } })
            else { return false }
            return stride(from: 3, to: moves.count, by: 2).contains { fork($0) != nil }
        case .noMate:
            return positions.last?.isCheckmate != true
        case .winsLoose, .winsOutnumbered, .winsByCheaper:
            guard positions.last?.isCheckmate != true else { return false }
            let before = positions[1].pieces, move = moves[1]
            guard let taken = positions[1].capturedSquare(for: move), let piece = before[taken], piece.kind != .pawn,
                let mover = before[move.from]
            else { return false }
            let defenders = Board.attackers(of: taken, by: piece.side, before).count
            let attackers = Board.attackers(of: taken, by: mover.side, before).count
            switch self {
            case .winsLoose: return defenders == 0
            case .winsOutnumbered:
                return defenders > 0 && attackers > defenders
            default: return Board.value(mover.kind) < Board.value(piece.kind) && (defenders > 0 || mover.kind == .pawn)
            }
        case .punishesTheirMove:
            guard positions.last?.isCheckmate != true, moves[1].to == moves[0].to,
                positions[1].capturedSquare(for: moves[1]) != nil, let theirs = positions[1].pieces[moves[0].to], theirs.kind != .pawn
            else { return false }
            let now = positions[1].pieces
            return Board.attacks(from: moves[0].to, theirs, now).contains { square in
                guard let target = now[square], target.side != theirs.side, target.kind != .pawn else { return false }
                return Board.value(target.kind) > Board.value(theirs.kind) || Board.attackers(of: square, by: target.side, now).isEmpty
            }
        case .ladder:
            guard let last = positions.last, last.isCheckmate else { return false }
            let solver = positions[1].pieces[moves[1].from]?.side
            let heavy = positions[1].pieces.values.filter { $0.side == solver && ($0.kind == .rook || $0.kind == .queen) }
            guard heavy.count >= 2 else { return false }
            let byHeavy = stride(from: 1, to: moves.count, by: 2).allSatisfy { ply in
                let kind = positions[ply].pieces[moves[ply].from]?.kind
                return kind == .rook || kind == .queen
            }
            guard byHeavy, let king = last.pieces.first(where: { $0.value.kind == .king && $0.value.side != solver })?.key else { return false }
            return king.rank == 0 || king.rank == 7 || king.file == 0 || king.file == 7
        case .pawnRace:
            guard puzzle.record.start.pieces.values.allSatisfy({ $0.kind == .king || $0.kind == .pawn }) else { return false }
            return stride(from: 1, to: moves.count, by: 2).contains { moves[$0].promotion != nil }
        case .rookBehindPassedPawn:
            guard positions.last?.isCheckmate != true,
                puzzle.record.start.pieces.values.allSatisfy({ [.king, .rook, .pawn].contains($0.kind) })
            else { return false }
            return Self.rookBehindPassedPawn(positions[2].pieces)
        }
    }

    /// A rook on a passed pawn's file, on the side the pawn has come from, with nothing between them.
    static func rookBehindPassedPawn(_ pieces: [Square: Piece]) -> Bool {
        for (square, pawn) in pieces where pawn.kind == .pawn {
            let ahead = pawn.side == .white ? 1 : -1
            let passed = !pieces.contains { other, piece in
                piece.kind == .pawn && piece.side != pawn.side && abs(other.file - square.file) <= 1
                    && (other.rank - square.rank) * ahead > 0
            }
            guard passed else { continue }
            var rank = square.rank - ahead
            while let behind = Square(file: square.file, rank: rank) {
                if let piece = pieces[behind] {
                    if piece.kind == .rook { return true }
                    break
                }
                rank -= ahead
            }
        }
        return false
    }
}

public struct Step: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// The step's one idea: it opens the step, recaps it on return, and closes each set.
    public let line: String
    public let parts: [Part]
    public let themes: [String]
    public let filter: StepFilter?
    /// Lichess puzzle ids shown in the concept part, in order.
    public let concept: [String]
    /// The positions the goal part plays out against the tables.
    public let goal: Goal?
    /// Served from forks found in the player's own finished games, not from the bundled puzzles.
    public let ownGames: Bool

    init(
        _ id: String, _ name: String, _ line: String, _ parts: [Part], themes: [String], filter: StepFilter? = nil,
        concept: [String] = [], goal: Goal? = nil, ownGames: Bool = false
    ) {
        self.goal = goal
        self.ownGames = ownGames
        self.id = id
        self.name = name
        self.line = line
        self.parts = parts
        self.themes = themes
        self.filter = filter
        self.concept = concept
    }

    /// The bundled puzzles this step drills: any of its themes, then its filter.
    public func entries(in set: PuzzleSet) -> [PuzzleSet.Entry] {
        set.entries.filter { entry in
            guard entry.themeList.contains(where: themes.contains) else { return false }
            guard let filter else { return true }
            return (try? set.puzzle(entry)).map(filter.matches) ?? false
        }
    }
}

public struct Journey: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let line: String
    public let steps: [Step]
}

/// The five Phase 1 journeys. Every name and line was approved by Chase on 2026-12-12, in the playful pass.
public enum Catalog {
    public static let all = [moveSafety, forks, matingNets, endgameBasics, rookEndings]

    static let finalMix = "Every idea in the journey, shuffled, with the labels torn off."

    public static let moveSafety = Journey(id: "move-safety", name: "Move safety", line: "Count what can be taken before you let go of the piece.", steps: [
        Step("attackers", "Attackers and defenders", "When a piece has more attackers than defenders, start saying goodbye to it.", [.concept, .drill], themes: ["hangingPiece", "trappedPiece", "pin", "skewer", "discoveredAttack"], filter: .winsOutnumbered, concept: ["64IMd", "Dd4uh", "3JZAt"]),
        Step("cheaper", "Cheaper attackers", "A defender won't save a piece from a cheaper attacker. Nobody trades a knight for a pawn on purpose.", [.concept, .drill], themes: ["hangingPiece", "trappedPiece", "pin", "skewer", "discoveredAttack"], filter: .winsByCheaper, concept: ["aujW3", "a1RCf", "nFNsJ"]),
        Step("undefended", "Undefended pieces", "Before you move, find every piece with no one watching it, yours and theirs.", [.concept, .drill], themes: ["hangingPiece"], filter: .winsLoose, concept: ["9vfdK", "WFqfc", "Plx4I"]),
        Step("their-move", "What their move does", "Every move your opponent makes is aimed at something. Find the target before you answer.", [.concept, .drill], themes: ["hangingPiece", "trappedPiece"], filter: .punishesTheirMove, concept: ["uMWj4", "9MibA", "QqDzS"]),
        Step("trapped", "Trapped pieces", "A piece with no safe square can be hunted down, even when it is defended.", [.concept, .drill], themes: ["trappedPiece"], filter: .noMate, concept: ["YLAZb", "m0G0m", "vezTu"]),
        Step("blunder-check", "The blunder check", "Before your fingers leave the piece, look at every check and capture they'll have next.", [.concept, .mix], themes: ["hangingPiece", "trappedPiece"], filter: .noMate, concept: ["3UaSz", "tz4xW", "jqqUU"]),
        Step("mix", "Final mix", finalMix, [.mix], themes: ["hangingPiece", "trappedPiece"]),
    ])

    public static let forks = Journey(id: "forks", name: "Forks", line: "One piece lands between two targets, and only one can get away.", steps: [
        Step("knight", "Knight forks", "The knight jumps in from an odd angle and hits two pieces at once. Nothing can block a jump.", [.concept, .guided, .drill],
             themes: ["fork"], filter: .forkBy(.knight), concept: ["VorAm", "OsxDc", "DG9DE"]),
        Step("pawn", "Pawn forks", "A pawn steps up and attacks two pieces at once, both worth more than it. It's the cheapest fork there is.", [.concept, .guided, .drill],
             themes: ["fork"], filter: .forkBy(.pawn), concept: ["gApWQ", "ccJmP", "RBVFM"]),
        Step("queen", "Queen forks", "The queen reaches in eight directions, so her two targets can sit on opposite sides of the board.", [.concept, .guided, .drill],
             themes: ["fork"], filter: .forkBy(.queen), concept: ["XEeoV", "YbtPy", "kQDKp"]),
        Step("check", "Forks with check", "When one target is the king, the king has to move first, and the other piece waits to be taken.", [.concept, .drill],
             themes: ["fork"], filter: .forkWithCheck, concept: ["PpKgk", "dgXOC", "f9ap7"]),
        Step("bring", "Bringing a piece to the fork", "A capture or a check comes first and drags a piece onto the square where the fork is waiting.", [.concept, .drill, .stretch],
             themes: ["fork"], filter: .forkAfterFirstMove, concept: ["RSW68", "3ICzs", "4xhXp"]),
        Step("own", "In your games", "A fork you walked past in one of your own games", [.drill], themes: [], ownGames: true),
        Step("mix", "Final mix", finalMix, [.mix], themes: ["fork", "pin", "skewer", "discoveredAttack"]),
    ])

    public static let matingNets = Journey(id: "mating-nets", name: "Mating nets", line: "Catch the king on the back row, inside its own pieces, or in a corner.", steps: [
        Step("what-mate-is", "What mate is", "Mate is a check with no answer. No block, no capture, and nowhere left to step.", [.concept, .drill], themes: ["mateIn1"], concept: ["9pqIV", "cLWKN", "mhXBU"]),
        Step("ladder", "The ladder", "Two rooks, or a rook and a queen, take turns stepping up the board until the king runs out of rows.", [.concept, .drill, .goal], themes: ["mateIn1", "mateIn2"], filter: .ladder, concept: ["vAcmU", "9fsV3", "NQTCf"], goal: Goal(.mate, GoalStarts.ladder)),
        Step("back-rank", "Back-rank mate", "A king tucked behind its own pawns has nowhere to go when a rook lands on the back row.", [.concept, .guided, .drill], themes: ["backRankMate"], concept: ["Q45q9", "byCvw", "y6mPw"]),
        Step("smothered", "Smothered mate", "A king packed in by its own pieces can be mated by a single knight.", [.concept, .guided, .drill], themes: ["smotheredMate"], concept: ["nRzIM", "ftiCj", "8L5KU"]),
        Step("corner", "Rook and knight in the corner", "In the corner, the rook gives check and the knight covers the last way out.", [.concept, .drill], themes: ["arabianMate", "cornerMate"], concept: ["gE5F9", "aJecZ", "77nqj"]),
        Step("anastasia", "Anastasia's mate and the hook", "On the edge of the board, the knight blocks the exits and a rook or queen delivers the check.", [.concept, .drill], themes: ["anastasiaMate", "hookMate"], concept: ["BIdgZ", "mvlvq", "909gk"]),
        Step("mix", "Final mix", finalMix, [.mix], themes: ["mateIn1", "mateIn2", "backRankMate", "smotheredMate", "arabianMate", "cornerMate", "anastasiaMate", "hookMate"]),
    ])

    public static let endgameBasics = Journey(id: "endgame-basics", name: "Endgame basics", line: "Mate with a lone queen or rook, and walk a pawn all the way to queen.", steps: [
        Step("queen-mate", "King and queen mate", "The queen shrinks the king's box one move at a time, then your king walks up to finish it.", [.concept, .goal], themes: [], goal: Goal(.mate, GoalStarts.queenMate)),
        Step("rook-mate", "King and rook mate", "The rook draws a line the king can't cross, and your king shoves it toward the edge.", [.concept, .goal], themes: [], goal: Goal(.mate, GoalStarts.rookMate)),
        Step("square", "The square", "Draw a square from the pawn to its last row. If the king can step inside, the pawn gets caught.", [.concept, .goal, .drill], themes: ["promotion", "advancedPawn"], filter: .pawnRace, goal: Goal(.catchThePawn, GoalStarts.square)),
        Step("opposition", "Opposition", "When the kings stand face to face, whoever has to move gives ground.", [.concept, .goal], themes: [], goal: Goal(.queen, GoalStarts.opposition)),
        Step("key-squares", "Key squares", "Get your king onto a key square in front of its pawn, and the pawn will make it to queen.", [.concept, .goal], themes: [], goal: Goal(.queen, GoalStarts.keySquares)),
        Step("mix", "Final mix", finalMix, [.mix], themes: ["pawnEndgame", "promotion", "advancedPawn"]),
    ])

    public static let rookEndings = Journey(id: "rook-endings", name: "Rook endings", line: "Squeeze the win from an extra pawn, or hold the draw a pawn short.", steps: [
        Step("cut-off", "Cut the king off", "Park your rook on a file the king can't cross, and keep it away from your pawn.", [.concept, .goal], themes: [], goal: Goal(.queen, GoalStarts.cutOff)),
        Step("lucena", "Lucena: build a bridge", "Your king steps out from in front of the pawn, and your rook builds a bridge the checks can't cross.", [.concept, .goal], themes: [], goal: Goal(.queen, GoalStarts.lucena)),
        Step("philidor", "Philidor: the third-row defense", "Keep your rook on your third row. The moment their pawn steps onto it, swing behind and check.", [.concept, .goal], themes: [], goal: Goal(.hold(10), GoalStarts.philidor)),
        Step("behind", "Rooks behind passed pawns", "Put your rook behind a passed pawn, whoever's pawn it is.", [.concept, .drill], themes: ["rookEndgame"], filter: .rookBehindPassedPawn),
        Step("mix", "Final mix", finalMix, [.mix], themes: ["rookEndgame"]),
    ])
}
