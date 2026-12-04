import Lichess
import Rules

/// Why a call on a game was turned away before anything left the Mac.
public enum GameError: Error, Sendable, Hashable {
    case illegalMove
    case notYourTurn
    case busy
    case gameOver
    case nothingPlaced
    case notAvailable

    /// Short words for the status line.
    public var words: String {
        switch self {
        case .illegalMove: "That move is not legal. Try another."
        case .notYourTurn: "It is not your move. Wait for theirs."
        case .busy: "A move is being sent."
        case .gameOver: "The game is over. Open Review to look back."
        case .nothingPlaced: "Nothing is placed. Place a move first."
        case .notAvailable: "That is not available now. Try again after the next move."
        }
    }
}

/// A line of play from a start position, with the position after each move.
struct Line: Sendable, Hashable {
    var positions: [Position]
    var moves: [Move] = []

    init(start: Position) {
        positions = [start]
    }

    var current: Position { positions[positions.count - 1] }

    @discardableResult
    mutating func append(_ move: Move) -> Bool {
        guard let next = current.applying(move) else { return false }
        positions.append(next)
        moves.append(move)
        return true
    }

    mutating func dropLast() {
        guard !moves.isEmpty else { return }
        moves.removeLast()
        positions.removeLast()
    }

    /// Reads space separated UCI. Castling is read in both forms and kept as the king's step. Nil on any move that is not legal.
    static func replay(start: Position, uci: String) -> Line? {
        var line = Line(start: start)
        for text in uci.split(separator: " ") {
            guard let move = UCI.normalize(String(text), in: line.current), line.append(move) else { return nil }
        }
        return line
    }
}

extension GameSnapshot {
    /// The position the board shows, with any placed or sent move drawn.
    public var current: Position { positions[positions.count - 1] }

    /// The pieces `side` has taken, from the move list, most valuable first.
    public func taken(by side: Side) -> [PieceKind] {
        var kinds: [PieceKind] = []
        for (index, move) in moves.enumerated() {
            let before = positions[index]
            guard before.sideToMove == side, let square = before.capturedSquare(for: move),
                  let piece = before.piece(at: square), piece.side != side
            else { continue }
            kinds.append(piece.kind)
        }
        return kinds.sorted { Self.value($0) > Self.value($1) }
    }

    /// Material on the board for `side` minus the other side's, in pawns. A promotion counts.
    public func materialLead(for side: Side) -> Int {
        var lead = 0
        for piece in current.pieces.values {
            lead += piece.side == side ? Self.value(piece.kind) : -Self.value(piece.kind)
        }
        return lead
    }

    /// The side whose clock is counting down. Real time starts once both sides have moved. Correspondence counts from the start.
    public var clockRunsFor: Side? {
        guard result == nil else { return nil }
        let pending = (sendState == .placed || sendState == .sending) && placedMove != nil ? 1 : 0
        let served = positions.count - 1 - pending
        if kind != .correspondence, served < 2 { return nil }
        return positions[max(served, 0)].sideToMove
    }

    /// What `side`'s clock reads at `now`: the reading less the time since it was learned, for the side that is running.
    public func remaining(for side: Side, at now: ContinuousClock.Instant) -> Duration? {
        guard let reading = side == .white ? whiteClock : blackClock else { return nil }
        guard clockRunsFor == side else { return reading.remaining }
        return max(.zero, reading.remaining - max(.zero, now - reading.learnedAt))
    }

    private static func value(_ kind: PieceKind) -> Int {
        switch kind {
        case .king: 0
        case .queen: 9
        case .rook: 5
        case .bishop, .knight: 3
        case .pawn: 1
        }
    }
}

extension EndReason {
    /// Whether a last move lands before the result, from the table of endings in spec/04.
    public var landsLastMove: Bool {
        switch self {
        case .checkmate, .stalemate, .repetition, .fiftyMoveRule, .insufficientMaterial: true
        case .resignation, .time, .agreement, .aborted, .other: false
        }
    }
}

extension GameResult {
    /// What the status line says when the game ends.
    public var statusLine: String {
        func name(_ side: Side) -> String { side == .white ? "White" : "Black" }
        switch (outcome, reason) {
        case (.aborted, _): return "Game aborted."
        case (.win(let side), .checkmate): return "Checkmate. \(name(side)) wins."
        case (.win(let side), .resignation): return "\(name(side.opposite)) resigned. \(name(side)) wins."
        case (.win(let side), .time): return "\(name(side)) wins on time."
        case (.win(let side), _): return "\(name(side)) wins."
        case (.draw, .agreement): return "Draw by agreement."
        case (.draw, .time): return "Draw by insufficient material."
        case (.draw, .stalemate): return "Stalemate. Draw."
        case (.draw, .repetition): return "Draw by repetition."
        case (.draw, .fiftyMoveRule): return "Draw by the fifty-move rule."
        case (.draw, .insufficientMaterial): return "Draw by insufficient material."
        case (.draw, _): return "Draw."
        }
    }
}

enum Endings {
    /// Maps the stream's status and winner. Nil while the game is on.
    static func result(status: String, winner: PlayerColor?, line: Line) -> GameResult? {
        let side = winner.flatMap { Side(rawValue: $0.rawValue) }
        func win(_ reason: EndReason) -> GameResult {
            side.map { GameResult(outcome: .win($0), reason: reason) } ?? GameResult(outcome: .draw, reason: reason)
        }
        switch status {
        case "created", "started": return nil
        case "aborted", "noStart": return GameResult(outcome: .aborted, reason: .aborted)
        case "mate": return win(.checkmate)
        case "resign": return win(.resignation)
        case "stalemate": return GameResult(outcome: .draw, reason: .stalemate)
        case "timeout", "outoftime":
            return side == nil ? GameResult(outcome: .draw, reason: .time) : win(.time)
        case "insufficientMaterialClaim": return GameResult(outcome: .draw, reason: .insufficientMaterial)
        case "draw": return GameResult(outcome: .draw, reason: drawReason(line))
        default: return win(.other)
        }
    }

    /// The server says only "draw", so the line says which kind.
    static func drawReason(_ line: Line) -> EndReason {
        automaticDraw(line) ?? .agreement
    }

    /// The draws the position itself decides, with no offer.
    static func automaticDraw(_ line: Line) -> EndReason? {
        let key = line.current.key
        if line.positions.filter({ $0.key == key }).count >= 3 { return .repetition }
        if let clock = line.current.fen.split(separator: " ").dropFirst(4).first.flatMap({ Int($0) }), clock >= 100 {
            return .fiftyMoveRule
        }
        if insufficient(line.current) { return .insufficientMaterial }
        return nil
    }

    static func insufficient(_ position: Position) -> Bool {
        let others = position.pieces.filter { $0.value.kind != .king }
        if others.isEmpty { return true }
        if others.values.contains(where: { [.pawn, .rook, .queen].contains($0.kind) }) { return false }
        if others.count == 1 { return true }
        guard others.values.allSatisfy({ $0.kind == .bishop }) else { return false }
        return Set(others.keys.map { ($0.file + $0.rank) % 2 }).count == 1
    }
}
