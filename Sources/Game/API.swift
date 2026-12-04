import Lichess
import Rules

/// Where a move stands between the hand and the server (spec/04).
public enum SendState: Sendable, Hashable {
    case none
    case placed
    case sending
    case sent
    case refused(reason: String)
}

public enum GameKind: Sendable, Hashable {
    case realTime
    case correspondence
    case local
}

/// The clock a game was made with, read once from the game stream's first message.
public enum TimeControl: Sendable, Hashable {
    case realTime(initial: Duration, increment: Duration)
    case correspondence(daysPerMove: Int)
    /// A local game with no clock.
    case none

    /// The time the low-time threshold is measured against: the initial time, or the days per move.
    public var basis: Duration? {
        switch self {
        case .realTime(let initial, _): initial
        case .correspondence(let days): .seconds(days * 86_400)
        case .none: nil
        }
    }
}

/// A clock as last learned. The display subtracts the time since `learnedAt` for the side to move.
public struct ClockReading: Sendable, Hashable {
    public var remaining: Duration
    public var learnedAt: ContinuousClock.Instant

    public init(remaining: Duration, learnedAt: ContinuousClock.Instant) {
        self.remaining = remaining
        self.learnedAt = learnedAt
    }
}

public struct PlayerInfo: Sendable, Hashable {
    public var name: String
    public var rating: Int?
    public var title: String?

    public init(name: String, rating: Int? = nil, title: String? = nil) {
        self.name = name
        self.rating = rating
        self.title = title
    }
}

public enum GameOutcome: Sendable, Hashable {
    case win(Side)
    case draw
    case aborted
}

public enum EndReason: Sendable, Hashable {
    case checkmate, resignation, time, agreement, stalemate, repetition, fiftyMoveRule, insufficientMaterial, aborted, other
}

public struct GameResult: Sendable, Hashable {
    public var outcome: GameOutcome
    public var reason: EndReason

    public init(outcome: GameOutcome, reason: EndReason) {
        self.outcome = outcome
        self.reason = reason
    }
}

/// The side that made each offer that is waiting for an answer.
public struct PendingOffers: Sendable, Hashable {
    public var drawOfferedBy: Side?
    public var takebackProposedBy: Side?

    public init(drawOfferedBy: Side? = nil, takebackProposedBy: Side? = nil) {
        self.drawOfferedBy = drawOfferedBy
        self.takebackProposedBy = takebackProposedBy
    }
}

public enum OfferKind: Sendable, Hashable {
    case draw, takeback
}

/// Everything the board, strips, record and status line need about one game. The server's move list is the truth.
public struct GameSnapshot: Sendable, Hashable {
    public var id: String
    public var kind: GameKind
    /// `positions[0]` is the start and `positions[n]` follows `moves[n - 1]`.
    public var positions: [Position]
    public var moves: [Move]
    public var playerSide: Side
    public var players: [Side: PlayerInfo]
    public var timeControl: TimeControl
    public var whiteClock: ClockReading?
    public var blackClock: ClockReading?
    public var lastMove: Move?
    public var result: GameResult?
    public var offers: PendingOffers
    public var sendState: SendState
    public var placedMove: Move?
    public var premove: Move?
    /// True while the game can still be aborted, so the record's foot reads Abort and not Resign.
    public var isAbortable: Bool
    /// A line for the status line that holds for this snapshot only, such as a placed move taken back.
    public var notice: String?

    public init(
        id: String, kind: GameKind, positions: [Position], moves: [Move], playerSide: Side,
        players: [Side: PlayerInfo], timeControl: TimeControl = .none, whiteClock: ClockReading? = nil, blackClock: ClockReading? = nil,
        lastMove: Move? = nil, result: GameResult? = nil, offers: PendingOffers = PendingOffers(),
        sendState: SendState = .none, placedMove: Move? = nil, premove: Move? = nil, isAbortable: Bool = false,
        notice: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.positions = positions
        self.moves = moves
        self.playerSide = playerSide
        self.players = players
        self.timeControl = timeControl
        self.whiteClock = whiteClock
        self.blackClock = blackClock
        self.lastMove = lastMove
        self.result = result
        self.offers = offers
        self.sendState = sendState
        self.placedMove = placedMove
        self.premove = premove
        self.isAbortable = isAbortable
        self.notice = notice
    }
}

/// One game, live or local. Snapshots arrive in order and each one replaces the last.
///
/// A live game that cannot go on ends its snapshots after one last snapshot whose `notice` says why, and
/// `LichessGame.unplayableReason` holds the same words.
public protocol GameSource: Sendable {
    var snapshots: AsyncStream<GameSnapshot> { get }

    /// Sets a move down. In real time it is sent at once, and in correspondence it waits for `send`.
    func place(_ move: Move) async throws
    func send() async throws
    /// Withdraws the placed move. Nothing has left the Mac.
    func takeBack() async
    /// Asks the opponent for a takeback. Local games have no opponent and take the move back at once.
    func askTakeback() async throws
    /// Real time only. The server has no premove, so this game holds it.
    func premove(_ move: Move?) async
    func offerDraw() async throws
    func answerOffer(_ offer: OfferKind, accept: Bool) async throws
    func resign() async throws
    func abort() async throws
    /// Ends the game on this side: a placed move is dropped, the lock is cleared and the snapshots finish.
    func close() async
}
