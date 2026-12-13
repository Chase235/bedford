import AppKit
import AVFoundation
import Design
import QuartzCore
import Rules

public struct ResultPlate: Sendable, Hashable {
    public enum Score: Sendable, Hashable { case one, zero, half }

    public var square: Square
    public var score: Score

    public init(square: Square, score: Score) {
        self.square = square
        self.score = score
    }
}

public enum GameKind: Sendable, Hashable {
    case realTime
    case correspondence
}

public enum SendState: Sendable, Hashable {
    case idle
    /// The request is out. Nothing in this game can be moved and the tint holds.
    case sending
    case refused
}

/// What the board shows. The board draws it and decides nothing about it.
public struct BoardModel: Sendable, Hashable {
    public var position: Position
    public var orientation: Side
    public var lastMove: Move?
    public var placedMove: Move?
    public var checkSquare: Square?
    public var resultPlates: [ResultPlate]
    public var movableSide: Side?
    public var kind: GameKind = .realTime
    public var sendState: SendState = .idle
    /// A real-time premove, drawn as the piece on its square in the placed tint.
    public var premove: Move?
    /// The app has stepped back through the game. The board shows it and allows no move.
    public var viewingEarlier = false
    public var isFinished = false
    /// A tried move that `position` already holds. Its squares take the placed tint and never the accent.
    public var triedMove: Move?
    /// The app keeps a line of tried moves for this game, so a piece of either side moves when it is that side's turn
    /// on the position the board stands on.
    public var triesLine = false

    public init(
        position: Position, orientation: Side = .white, lastMove: Move? = nil, placedMove: Move? = nil,
        checkSquare: Square? = nil, resultPlates: [ResultPlate] = [], movableSide: Side? = nil
    ) {
        self.position = position
        self.orientation = orientation
        self.lastMove = lastMove
        self.placedMove = placedMove
        self.checkSquare = checkSquare
        self.resultPlates = resultPlates
        self.movableSide = movableSide
    }
}

public struct BoardArrow: Sendable, Hashable {
    public var from: Square
    public var to: Square

    public init(from: Square, to: Square) {
        self.from = from
        self.to = to
    }
}

@MainActor
public protocol BoardDelegate: AnyObject {
    func board(_ board: BoardView, legalDestinationsFrom square: Square) -> Set<Square>
    func board(_ board: BoardView, didMake move: Move, dragged: Bool)
    /// A pawn reached the last rank. The delegate shows the picker and answers with finishPromotion.
    func board(_ board: BoardView, needsPromotionFrom from: Square, to: Square)
    /// Escape reached the board with nothing of its own to let go: no picker, hand, selection or frame. A placed move
    /// is the app's to take back, by calling `takeBackPlacedMove()`.
    func boardDidPressEscape(_ board: BoardView)
    /// The player picked up another piece, so the board took back the placed move. The app clears it from the model.
    func boardDidTakeBackPlacedMove(_ board: BoardView)
    /// The player picked up another piece, so the board put the premoved piece back. The app clears the premove.
    func boardDidClearPremove(_ board: BoardView)
    /// A piece was dropped, or a second square was chosen, where it cannot go. The board names no square and no reason.
    func boardDidRefuseMove(_ board: BoardView)
    /// The pointer went down, or Space was pressed, on the board.
    func boardDidPress(_ board: BoardView)
    /// The pointer went down on a piece while the board shows an earlier move. The board moves nothing.
    func boardDidPressPieceLookingBack(_ board: BoardView)
}

extension BoardDelegate {
    public func boardDidTakeBackPlacedMove(_ board: BoardView) {}
    public func boardDidClearPremove(_ board: BoardView) {}
    public func boardDidRefuseMove(_ board: BoardView) {}
    public func boardDidPress(_ board: BoardView) {}
    public func boardDidPressPieceLookingBack(_ board: BoardView) {}
}
