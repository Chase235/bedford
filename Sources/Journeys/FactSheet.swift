import Foundation
import Rules

/// A piece on a square, in the position before or after the explained move.
public struct PieceAt: Sendable, Hashable {
    public enum When: Sendable, Hashable { case before, after }
    public let kind: PieceKind
    public let side: Side
    public let square: Square
    public let when: When

    public init(_ kind: PieceKind, _ side: Side, _ square: Square, _ when: When) {
        self.kind = kind
        self.side = side
        self.square = square
        self.when = when
    }
}

/// One fact the code found. Every explanation cites these and nothing else.
public enum Claim: Sendable, Hashable {
    case captures(PieceAt)
    case check
    case mate
    /// The moved piece attacks two or more targets worth hitting: the king, a piece worth more, or an undefended one.
    case fork(attacker: PieceAt, targets: [PieceAt])
    /// A slider holds a piece in front of the king or a piece worth more.
    case pin(pinner: PieceAt, pinned: PieceAt, behind: PieceAt)
    /// A piece attacked and defended by nothing, after the move.
    case undefended(PieceAt)
    /// The theme the puzzle or lesson is tagged with.
    case theme(String)
}

/// How a position stands for the side that moved, from its chance of winning.
public enum Judgment: Sendable, Hashable, CaseIterable {
    case winning, level, losing
    case mistake, blunder

    /// Win-chance bands, in points out of 100 for the side that moved. Positions between the bands get
    /// no judgment word (Chase, 2026-12-12). Planning figures; the drops follow Lichess's mistake and
    /// blunder steps (0.2 and 0.3 on its -1 to 1 scale).
    public func holds(before: Double, after: Double) -> Bool {
        switch self {
        case .winning: after >= 80
        case .level: (40..<60).contains(after)
        case .losing: after < 20
        case .mistake: before - after >= 10
        case .blunder: before - after >= 15
        }
    }

    /// Lichess's centipawn to win-chance curve, in points out of 100.
    public static func winChance(centipawns: Int) -> Double {
        50 + 50 * (2 / (1 + exp(-0.00368208 * Double(centipawns))) - 1)
    }
}

/// Everything the code knows about one move. Explanations may use nothing else.
public struct FactSheet: Sendable {
    public let before: Position
    public let after: Position
    public let move: Move
    public let san: String
    public let mover: Side
    /// The verified line from `before`, the explained move first.
    public let line: [Move]
    /// Chance of winning for the mover, out of 100, when an engine or table supplied it.
    public let winBefore: Double?
    public let winAfter: Double?
    public let claims: [Claim]

    public init?(before: Position, line: [Move], themes: [String] = [], winBefore: Double? = nil, winAfter: Double? = nil) {
        guard let move = line.first, let after = before.applying(move) else { return nil }
        self.before = before
        self.after = after
        self.move = move
        self.line = line
        san = before.san(for: move)
        mover = before.sideToMove
        self.winBefore = winBefore
        self.winAfter = winAfter
        claims = Self.find(before: before, after: after, move: move, mover: before.sideToMove) + themes.map(Claim.theme)
    }

    static func find(before: Position, after: Position, move: Move, mover: Side) -> [Claim] {
        var out: [Claim] = []
        let was = before.pieces, now = after.pieces
        let foe = mover.opposite
        if let taken = before.capturedSquare(for: move), let piece = was[taken] {
            out.append(.captures(PieceAt(piece.kind, piece.side, taken, .before)))
        }
        if after.isCheckmate { out.append(.mate) } else if after.isCheck { out.append(.check) }

        if let moved = now[move.to] {
            let mine = Board.value(moved.kind)
            let targets = Board.attacks(from: move.to, moved, now).sorted(by: Board.order).compactMap { s -> PieceAt? in
                guard let p = now[s], p.side == foe else { return nil }
                let loose = Board.attackers(of: s, by: foe, now).isEmpty
                guard p.kind == .king || Board.value(p.kind) > mine || loose else { return nil }
                return PieceAt(p.kind, p.side, s, .after)
            }
            if targets.count >= 2 {
                out.append(.fork(attacker: PieceAt(moved.kind, moved.side, move.to, .after), targets: targets))
            }
        }

        for (from, slider) in now.sorted(by: { Board.order($0.key, $1.key) }) where !Board.rays(slider.kind).isEmpty {
            for (df, dr) in Board.rays(slider.kind) {
                var hit: [(Square, Piece)] = []
                var step = 1
                while hit.count < 2, let s = Square(file: from.file + df * step, rank: from.rank + dr * step) {
                    if let p = now[s] { hit.append((s, p)) }
                    step += 1
                }
                guard hit.count == 2, hit[0].1.side != slider.side, hit[1].1.side != slider.side,
                    hit[1].1.kind == .king || Board.value(hit[1].1.kind) > Board.value(hit[0].1.kind)
                else { continue }
                out.append(.pin(
                    pinner: PieceAt(slider.kind, slider.side, from, .after),
                    pinned: PieceAt(hit[0].1.kind, hit[0].1.side, hit[0].0, .after),
                    behind: PieceAt(hit[1].1.kind, hit[1].1.side, hit[1].0, .after)))
            }
        }

        for (s, p) in now.sorted(by: { Board.order($0.key, $1.key) }) where p.kind != .king {
            if !Board.attackers(of: s, by: p.side.opposite, now).isEmpty, Board.attackers(of: s, by: p.side, now).isEmpty {
                out.append(.undefended(PieceAt(p.kind, p.side, s, .after)))
            }
        }
        return out
    }
}

/// A sentence before it is worded: what it cites, names, plays and judges. Templates and any model
/// phrasing both produce drafts; only drafts that pass the five checks are worded and shown.
public struct Draft: Sendable, Hashable {
    public var cites: [Claim]
    public var names: [PieceAt]
    /// Moves the sentence plays out, in UCI, from the position before the explained move.
    public var moves: [String]
    public var judgment: Judgment?

    public init(cites: [Claim], names: [PieceAt] = [], moves: [String] = [], judgment: Judgment? = nil) {
        self.cites = cites
        self.names = names
        self.moves = moves
        self.judgment = judgment
    }
}

/// The five checks, cheapest first (engine report, "The fact sheet, the guarded phrasing and the five checks").
public enum Check: Int, Sendable, Hashable, CaseIterable {
    case legalMoves = 1, piecesInPlace, citedFacts, judgmentBand, lineLength
}

extension FactSheet {
    /// The first check the draft fails, or nil when it passes all five.
    public func failure(_ draft: Draft) -> Check? {
        var position = before
        for text in draft.moves {
            guard let move = UCI.normalize(text, in: position), let next = position.applying(move) else { return .legalMoves }
            position = next
        }
        for name in draft.names {
            let board = name.when == .before ? before : after
            guard board.piece(at: name.square) == Piece(kind: name.kind, side: name.side) else { return .piecesInPlace }
        }
        if draft.cites.isEmpty || !draft.cites.allSatisfy(claims.contains) { return .citedFacts }
        if let judgment = draft.judgment {
            guard let winBefore, let winAfter, judgment.holds(before: winBefore, after: winAfter) else { return .judgmentBand }
        }
        if draft.moves.count > line.count || !zip(draft.moves, line.map(\.uci)).allSatisfy(==) { return .lineLength }
        return nil
    }

    /// The template draft for one claim. Built from the claim's own pieces, so it always passes.
    public func plain(_ claim: Claim) -> Draft {
        switch claim {
        case .captures(let p): Draft(cites: [claim], names: [p], moves: [move.uci])
        case .check, .mate: Draft(cites: [claim], moves: [move.uci])
        case .fork(let a, let t): Draft(cites: [claim], names: [a] + t, moves: [move.uci])
        case .pin(let a, let b, let c): Draft(cites: [claim], names: [a, b, c])
        case .undefended(let p): Draft(cites: [claim], names: [p])
        case .theme: Draft(cites: [claim])
        }
    }

    /// The draft to show: the proposal if it passes, otherwise the plain draft for its first citation.
    public func vetted(_ proposal: Draft) -> Draft? {
        if failure(proposal) == nil { return proposal }
        return proposal.cites.first(where: claims.contains).map(plain)
    }
}
