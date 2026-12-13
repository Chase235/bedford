import Board
import Design
import Foundation
import Game
import Rules

/// A clock as a strip draws it. The model builds it once per snapshot and the view asks for the text at the time it draws.
public struct ClockDisplay: Sendable, Hashable {
    public enum Scale: Sendable, Hashable {
        case realTime(initial: Duration)
        case correspondence(period: Duration)
    }

    public var reading: ClockReading
    public var runs: Bool
    public var scale: Scale

    public func remaining(at now: ContinuousClock.Instant) -> Duration {
        guard runs else { return reading.remaining }
        return max(.zero, reading.remaining - max(.zero, now - reading.learnedAt))
    }

    public func text(at now: ContinuousClock.Instant) -> String {
        switch scale {
        case .realTime: TimeText.realTime(remaining(at: now))
        case .correspondence: TimeText.correspondence(remaining(at: now))
        }
    }

    public func isLow(at now: ContinuousClock.Instant) -> Bool {
        let left = remaining(at: now)
        switch scale {
        case .realTime(let initial): return ClockRules.isLowRealTime(remaining: left, initial: initial)
        case .correspondence(let period): return ClockRules.isLowCorrespondence(remaining: left, period: period)
        }
    }

    public func showsTenths(at now: ContinuousClock.Instant) -> Bool {
        if case .realTime = scale { return ClockRules.showsTenths(remaining: remaining(at: now)) }
        return false
    }
}

public struct StripState: Sendable, Hashable {
    public var side: Side
    public var name: String
    public var title: String?
    public var rating: Int?
    /// Pieces this side has taken, most valuable first.
    public var taken: [PieceKind]
    /// The lead in pawns when this side is ahead, and zero otherwise.
    public var lead: Int
    public var clock: ClockDisplay?
    public var isToMove: Bool

    public var leadText: String? { lead > 0 ? "+\(lead)" : nil }
}

public enum GameActionKind: String, Sendable, Hashable, CaseIterable {
    case send, takeBackMove, offerDraw, askTakeback, resign, abort
    case acceptDraw, declineDraw, acceptTakeback, declineTakeback
    /// A finished game's way into Review, or into the reason Review is closed.
    case review
    /// Clears the line being tried. It sits at the foot of Moves, under the tried moves.
    case clearLine
    /// Offered once the opponent has been gone long enough for the server to allow it.
    case claimWin, claimDraw
}

public struct GameAction: Sendable, Hashable, Identifiable {
    public var kind: GameActionKind
    public var title: String
    public var isEnabled: Bool
    /// How long the button or Return is held to confirm, and nil for a plain press.
    public var hold: TimeInterval?
    public var id: GameActionKind { kind }
}

/// One line of the record: a move number and its two moves, with the ply each lands on.
public struct MoveRow: Sendable, Hashable {
    public var number: Int
    public var white: String?
    public var black: String?
    public var whitePly: Int?
    public var blackPly: Int?
}

/// The game on the board, as a value the views draw.
public struct PlayState: Sendable, Hashable {
    public var gameID: String
    public var isLocal: Bool
    public var board: BoardModel
    /// The strip above the board and the strip below it. Flipping the board swaps them.
    public var top: StripState
    public var bottom: StripState
    public var statusLine: String
    public var actions: [GameAction]
    public var moves: [MoveRow]
    /// The ply the board shows, and the plies played so far.
    public var ply: Int
    public var plyCount: Int
    public var isViewingEarlier: Bool
    public var typed: TypedMoveState
    public var result: GameResult?
    public var isAbortable: Bool
    public var kind: Game.GameKind
    /// Why Review would not open after the game ended, while that is the case.
    public var reviewNote: String?
    /// The line being tried past the game's own moves, while there is one.
    public var tried: TriedLineState?
    public var words = FootWords()
    /// The status line only says whose move it is, so focus leaves it out.
    public var statusRests = false
    /// The game moved on while an earlier move shows.
    public var hasMovedOn = false
}

enum Presenter {
    static func moveRows(start: Position, moves: [Move], positions: [Position]) -> [MoveRow] {
        var rows: [MoveRow] = []
        var number = start.fullMoveNumber
        for (index, move) in moves.enumerated() {
            let san = positions[index].san(for: move)
            let ply = index + 1
            if positions[index].sideToMove == .white {
                rows.append(MoveRow(number: number, white: san, black: nil, whitePly: ply, blackPly: nil))
            } else {
                if var last = rows.last, last.number == number, last.black == nil {
                    last.black = san
                    last.blackPly = ply
                    rows[rows.count - 1] = last
                } else {
                    rows.append(MoveRow(number: number, white: nil, black: san, whitePly: nil, blackPly: ply))
                }
                number += 1
            }
        }
        return rows
    }

    static func resultPlates(_ result: GameResult?, in position: Position) -> [ResultPlate] {
        guard let result else { return [] }
        func king(_ side: Side) -> Square? {
            position.pieces.first { $0.value.kind == .king && $0.value.side == side }?.key
        }
        switch result.outcome {
        case .aborted: return []
        case .draw: return Side.allCases.compactMap { king($0).map { ResultPlate(square: $0, score: .half) } }
        case .win(let winner):
            return [
                king(winner).map { ResultPlate(square: $0, score: .one) },
                king(winner.opposite).map { ResultPlate(square: $0, score: .zero) },
            ].compactMap { $0 }
        }
    }

    static func checkSquare(_ position: Position) -> Square? {
        guard position.isCheck else { return nil }
        return position.pieces.first { $0.value.kind == .king && $0.value.side == position.sideToMove }?.key
    }

    static func strip(
        side: Side, snapshot: GameSnapshot, viewing: Int?, truncatedTo: Int?, basis: Duration?,
        clocks: (white: ClockReading?, black: ClockReading?)
    ) -> StripState {
        let info = snapshot.players[side] ?? PlayerInfo(name: side == .white ? "White" : "Black")
        let shown = truncatedTo.map { snapshot.truncated(to: $0) } ?? snapshot
        let reading = side == .white ? clocks.white : clocks.black
        let clock = reading.map { reading -> ClockDisplay in
            let scale: ClockDisplay.Scale = snapshot.kind == .correspondence
                ? .correspondence(period: basis ?? reading.remaining)
                : .realTime(initial: basis ?? reading.remaining)
            return ClockDisplay(reading: reading, runs: viewing == nil && snapshot.clockRunsFor == side, scale: scale)
        }
        return StripState(
            side: side, name: info.name, title: info.title, rating: info.rating, taken: shown.taken(by: side),
            lead: max(0, shown.materialLead(for: side)), clock: clock,
            isToMove: shown.result == nil && shown.current.sideToMove == side
        )
    }

    static func actions(for snapshot: GameSnapshot) -> [GameAction] {
        guard snapshot.result == nil else { return [] }
        let busy = snapshot.sendState == .sending
        let placed = snapshot.sendState == .placed
        let mine = snapshot.playerSide
        var list: [GameAction] = []
        func add(_ kind: GameActionKind, _ title: String, enabled: Bool = true, hold: Bool = false) {
            list.append(GameAction(kind: kind, title: title, isEnabled: enabled && !busy, hold: hold ? Motion.hold : nil))
        }
        if placed {
            if snapshot.kind == .correspondence { add(.send, "Send") }
            add(.takeBackMove, "Take back move")
        }
        let isLocal = snapshot.kind == .local
        if let by = snapshot.offers.drawOfferedBy, isLocal || by != mine {
            add(.acceptDraw, "Accept draw", hold: true)
            add(.declineDraw, "Decline draw")
        } else if snapshot.offers.drawOfferedBy == nil {
            add(.offerDraw, "Offer draw", enabled: !placed && !snapshot.moves.isEmpty)
        }
        if let by = snapshot.offers.takebackProposedBy, by != mine {
            add(.acceptTakeback, "Accept takeback")
            add(.declineTakeback, "Decline takeback")
        } else if snapshot.offers.takebackProposedBy == nil {
            add(.askTakeback, "Ask for takeback", enabled: !placed && !snapshot.moves.isEmpty)
        }
        if snapshot.isAbortable {
            add(.abort, "Abort", hold: true)
        } else {
            add(.resign, "Resign", hold: true)
        }
        return list
    }

    static func sideWords(_ side: Side) -> String { side == .white ? "White" : "Black" }

    /// One line, from the snapshot's send state, offers, check, result or notice, in the spec's words.
    static func statusLine(
        snapshot: GameSnapshot, typed: TypedMoveState, viewing: Int?, reviewNotice: String?, movedOn: Bool = false
    ) -> String {
        if let viewing {
            guard snapshot.result == nil else {
                return viewing == 0 ? "Start of the game. Down returns." : MoveCount.text(ply: viewing, total: snapshot.moves.count) + ". Down returns."
            }
            let yours = movedOn && snapshot.kind != .local && snapshot.current.sideToMove == snapshot.playerSide
            let back = (yours ? " Your move." : "") + " Down or Back to now returns."
            return viewing == 0 ? "Start of the game." + back : MoveCount.text(ply: viewing, total: snapshot.moves.count) + ", looking back." + back
        }
        if let notice = snapshot.notice { return notice }
        if let result = snapshot.result { return reviewNotice ?? result.statusLine }
        if case .refused(let reason) = snapshot.sendState { return Words.withNextStep(reason, kind: snapshot.kind) }
        if !typed.isEmpty { return typed.statusLine }
        let mine = snapshot.playerSide
        let isLocal = snapshot.kind == .local
        if let by = snapshot.offers.drawOfferedBy {
            return isLocal || by != mine ? "Draw offered." : "You offered a draw. Waiting for an answer."
        }
        if let by = snapshot.offers.takebackProposedBy {
            return by != mine ? "Takeback offered." : "You asked for a takeback. Waiting for an answer."
        }
        let before = snapshot.positions.count >= 2 ? snapshot.positions[snapshot.positions.count - 2] : nil
        func placedSAN() -> String? {
            guard let move = snapshot.placedMove, let before else { return nil }
            return before.san(for: move)
        }
        switch snapshot.sendState {
        case .placed:
            if let san = placedSAN() { return "\(san) placed. Return sends, Escape takes it back." }
        case .sending:
            if let san = placedSAN() { return "Sending \(san)." }
            return "Sending your move."
        case .sent:
            if !isLocal, let move = snapshot.moves.last, snapshot.positions.count >= 2 {
                return "\(snapshot.positions[snapshot.positions.count - 2].san(for: move)) sent. Waiting for their move."
            }
        case .none, .refused:
            break
        }
        if let premove = snapshot.premove {
            return "Premove \(snapshot.current.san(for: premove)). Escape clears."
        }
        if snapshot.current.isCheck { return "Check" }
        if isLocal { return "\(sideWords(snapshot.current.sideToMove)) to move" }
        return snapshot.current.sideToMove == mine ? "Your move" : "Their move"
    }
}

extension GameSnapshot {
    /// The same game as it stood after `ply` moves, for stepping back and for the strips while looking back.
    func truncated(to ply: Int) -> GameSnapshot {
        let clamped = min(max(ply, 0), moves.count)
        var copy = self
        copy.positions = Array(positions.prefix(clamped + 1))
        copy.moves = Array(moves.prefix(clamped))
        copy.lastMove = copy.moves.last
        if clamped < moves.count { copy.result = nil }
        copy.placedMove = nil
        return copy
    }
}
