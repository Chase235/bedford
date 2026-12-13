import Foundation

/// The wire's colour. The Lichess target knows nothing of the board, so it keeps its own.
public enum PlayerColor: String, Codable, Sendable, Hashable {
    case white, black
}

public struct StatusInfo: Codable, Sendable, Hashable {
    public var id: Int
    public var name: String
}

public struct VariantInfo: Codable, Sendable, Hashable {
    public var key: String
    public var name: String
    public var short: String?
}

public struct PerfStat: Codable, Sendable, Hashable {
    public var games: Int?
    public var rating: Int?
    public var rd: Int?
    public var prog: Int?
    public var prov: Bool?
    public var rank: Int?
}

public struct AccountCounts: Codable, Sendable, Hashable {
    public var all: Int?
    public var rated: Int?
    public var draw: Int?
    public var loss: Int?
    public var win: Int?
    public var bookmark: Int?
    public var playing: Int?
    public var importedCount: Int?
    public var me: Int?

    enum CodingKeys: String, CodingKey {
        case all, rated, draw, loss, win, bookmark, playing, me
        case importedCount = "import"
    }
}

/// GET /api/account. Only `id` and `username` are required.
public struct Account: Codable, Sendable, Hashable {
    public var id: String
    public var username: String
    public var title: String?
    public var perfs: [String: PerfStat]?
    public var createdAt: Int64?
    public var seenAt: Int64?
    public var patron: Bool?
    public var url: String?
    public var count: AccountCounts?
}

extension Account {
    /// Sign-in rests on this read, so only the name is required. The rest is kept when it has the expected shape.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func loose<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        id = try c.decode(String.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        title = loose(.title)
        perfs = (loose(.perfs) as [String: Lossy<PerfStat>]?)?.compactMapValues(\.value)
        createdAt = loose(.createdAt)
        seenAt = loose(.seenAt)
        patron = loose(.patron)
        url = loose(.url)
        count = loose(.count)
    }
}

/// The other player. An AI has no id and carries its level in `ai`.
public struct Opponent: Codable, Sendable, Hashable {
    public var id: String?
    public var username: String?
    public var rating: Int?
    public var ratingDiff: Int?
    public var ai: Int?
}

/// One item of GET /api/account/playing. `secondsLeft` is absent for an unlimited game.
public struct NowPlayingGame: Codable, Sendable, Hashable {
    public var fullId: String
    public var gameId: String
    public var fen: String
    public var color: PlayerColor
    /// UCI, and the empty string before the first move.
    public var lastMove: String
    public var source: String
    public var status: StatusInfo
    public var variant: VariantInfo
    public var speed: String
    public var perf: String
    public var rated: Bool
    public var hasMoved: Bool
    public var opponent: Opponent
    public var isMyTurn: Bool
    public var secondsLeft: Int?
    public var tournamentId: String?
    public var swissId: String?
    public var winner: PlayerColor?
    public var rating: Int?
    public var ratingDiff: Int?
}

public struct PlayingList: Codable, Sendable, Hashable {
    /// Counts every game on the player's turn, not only the ones returned.
    public var nbMyTurn: Int
    public var nowPlaying: [NowPlayingGame]
    /// Games Lichess listed that Bedford could not read. While it is not zero the list is not the whole truth.
    public var unreadable = 0

    enum CodingKeys: String, CodingKey { case nbMyTurn, nowPlaying }
}

/// Reads one item of a list, or nothing, so one item Bedford cannot read does not lose the list.
struct Lossy<Value: Decodable>: Decodable {
    var value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension PlayingList {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let items = try c.decode([Lossy<NowPlayingGame>].self, forKey: .nowPlaying)
        nowPlaying = items.compactMap(\.value)
        unreadable = items.count - nowPlaying.count
        nbMyTurn = (try? c.decode(Int.self, forKey: .nbMyTurn)) ?? nowPlaying.count { $0.isMyTurn }
    }
}

extension NowPlayingGame {
    /// Only what a row and the lock need is required. The rest is read when it is there and has the expected shape.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func loose<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        gameId = try c.decode(String.self, forKey: .gameId)
        fen = try c.decode(String.self, forKey: .fen)
        color = try c.decode(PlayerColor.self, forKey: .color)
        variant = try c.decode(VariantInfo.self, forKey: .variant)
        speed = try c.decode(String.self, forKey: .speed)
        isMyTurn = try c.decode(Bool.self, forKey: .isMyTurn)
        fullId = loose(.fullId) ?? gameId
        lastMove = loose(.lastMove) ?? ""
        source = loose(.source) ?? ""
        status = loose(.status) ?? StatusInfo(id: 20, name: "started")
        perf = loose(.perf) ?? ""
        rated = loose(.rated) ?? false
        hasMoved = loose(.hasMoved) ?? false
        opponent = loose(.opponent) ?? Opponent()
        secondsLeft = loose(.secondsLeft)
        tournamentId = loose(.tournamentId)
        swissId = loose(.swissId)
        winner = loose(.winner)
        rating = loose(.rating)
        ratingDiff = loose(.ratingDiff)
    }
}

public struct Compat: Codable, Sendable, Hashable {
    public var bot: Bool?
    public var board: Bool?
}

/// The game in gameStart and gameFinish events. Only `fullId` and `gameId` are required, and `winner` and `ratingDiff` come with a finish.
public struct GameEventInfo: Codable, Sendable, Hashable {
    public var fullId: String
    public var gameId: String
    public var id: String?
    public var fen: String?
    public var color: PlayerColor?
    public var lastMove: String?
    public var source: String?
    public var status: StatusInfo?
    public var variant: VariantInfo?
    public var speed: String?
    public var perf: String?
    public var rating: Int?
    public var rated: Bool?
    public var hasMoved: Bool?
    public var opponent: Opponent?
    public var isMyTurn: Bool?
    public var secondsLeft: Int?
    public var winner: PlayerColor?
    public var ratingDiff: Int?
    public var compat: Compat?
    public var tournamentId: String?
}

public struct ChallengeUser: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var rating: Int?
    public var title: String?
    public var flair: String?
    public var patron: Bool?
    public var provisional: Bool?
    public var online: Bool?
    public var lag: Int?
}

public enum ChallengeTimeControl: Codable, Sendable, Hashable {
    case clock(limit: Int, increment: Int, show: String)
    case correspondence(daysPerTurn: Int)
    case unlimited

    enum CodingKeys: String, CodingKey { case type, limit, increment, show, daysPerTurn }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // The spec requires only `type`, so a missing number reads as zero and a missing label is built.
        switch try c.decode(String.self, forKey: .type) {
        case "clock":
            let limit = (try? c.decode(Int.self, forKey: .limit)) ?? 0
            let increment = (try? c.decode(Int.self, forKey: .increment)) ?? 0
            self = .clock(
                limit: limit, increment: increment,
                show: (try? c.decode(String.self, forKey: .show)) ?? "\(limit / 60)+\(increment)"
            )
        case "correspondence": self = .correspondence(daysPerTurn: (try? c.decode(Int.self, forKey: .daysPerTurn)) ?? 0)
        default: self = .unlimited
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .clock(limit, increment, show):
            try c.encode("clock", forKey: .type)
            try c.encode(limit, forKey: .limit)
            try c.encode(increment, forKey: .increment)
            try c.encode(show, forKey: .show)
        case let .correspondence(days):
            try c.encode("correspondence", forKey: .type)
            try c.encode(days, forKey: .daysPerTurn)
        case .unlimited:
            try c.encode("unlimited", forKey: .type)
        }
    }
}

public struct PerfLabel: Codable, Sendable, Hashable {
    public var icon: String?
    public var name: String
}

/// A challenge. `declineReason` and `declineReasonKey` appear only on a declined one.
public struct Challenge: Codable, Sendable, Hashable {
    public var id: String
    public var url: String
    public var status: String
    public var challenger: ChallengeUser
    public var destUser: ChallengeUser?
    public var variant: VariantInfo
    public var rated: Bool
    public var speed: String
    public var timeControl: ChallengeTimeControl
    public var color: String
    public var perf: PerfLabel
    public var finalColor: String?
    public var direction: String?
    public var initialFen: String?
    public var rematchOf: String?
    public var declineReason: String?
    public var declineReasonKey: String?
}

/// What arrives on GET /api/stream/event.
public enum LichessEvent: Decodable, Sendable, Hashable {
    case gameStart(GameEventInfo)
    case gameFinish(GameEventInfo)
    case challenge(Challenge, compat: Compat?)
    case challengeCanceled(Challenge)
    case challengeDeclined(Challenge)
    case unknown(type: String)

    enum CodingKeys: String, CodingKey { case type, game, challenge, compat }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "gameStart": self = .gameStart(try c.decode(GameEventInfo.self, forKey: .game))
        case "gameFinish": self = .gameFinish(try c.decode(GameEventInfo.self, forKey: .game))
        case "challenge":
            self = .challenge(try c.decode(Challenge.self, forKey: .challenge), compat: try c.decodeIfPresent(Compat.self, forKey: .compat))
        case "challengeCanceled": self = .challengeCanceled(try c.decode(Challenge.self, forKey: .challenge))
        case "challengeDeclined": self = .challengeDeclined(try c.decode(Challenge.self, forKey: .challenge))
        default: self = .unknown(type: type)
        }
    }
}

/// A side in gameFull. An AI side has `aiLevel` and may lack `id` and `name`.
public struct GamePlayer: Codable, Sendable, Hashable {
    public var id: String?
    public var name: String?
    public var title: String?
    public var rating: Int?
    public var ratingDiff: Int?
    public var provisional: Bool?
    public var aiLevel: Int?
}

public struct ClockSetting: Codable, Sendable, Hashable {
    public var initial: Int
    public var increment: Int
}

public struct Expiration: Codable, Sendable, Hashable {
    public var idleMillis: Int
    public var millisToMove: Int
}

/// The mutable part of a game. `moves` is space separated UCI. Times are milliseconds.
public struct GameState: Codable, Sendable, Hashable {
    public var type: String?
    public var moves: String
    public var wtime: Int
    public var btime: Int
    public var winc: Int
    public var binc: Int
    /// One of created, started, aborted, mate, resign, stalemate, timeout, draw, outoftime, cheat, noStart, unknownFinish, insufficientMaterialClaim, variantEnd.
    public var status: String
    public var wdraw: Bool?
    public var bdraw: Bool?
    public var wtakeback: Bool?
    public var btakeback: Bool?
    public var winner: PlayerColor?
    public var expiration: Expiration?
    public var rematch: String?
}

/// The first line of every game stream: the unchanging facts and the current state.
public struct GameFull: Codable, Sendable, Hashable {
    public var id: String
    public var variant: VariantInfo
    public var speed: String
    public var perf: PerfLabel
    public var rated: Bool
    public var createdAt: Int64
    public var white: GamePlayer
    public var black: GamePlayer
    /// "startpos" for the standard start.
    public var initialFen: String
    public var clock: ClockSetting?
    public var daysPerTurn: Int?
    public var tournamentId: String?
    public var state: GameState
}

public struct ChatLine: Codable, Sendable, Hashable {
    /// "player" or "spectator".
    public var room: String
    public var username: String
    public var text: String
}

public struct OpponentGone: Codable, Sendable, Hashable {
    public var gone: Bool
    public var claimWinInSeconds: Int?
}

/// What arrives on GET /api/board/game/stream/{gameId}.
public enum GameStreamEvent: Decodable, Sendable, Hashable {
    case gameFull(GameFull)
    case gameState(GameState)
    case chatLine(ChatLine)
    case opponentGone(OpponentGone)
    case unknown(type: String)

    enum CodingKeys: String, CodingKey { case type }

    public init(from decoder: any Decoder) throws {
        let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .type)
        switch type {
        case "gameFull": self = .gameFull(try GameFull(from: decoder))
        case "gameState": self = .gameState(try GameState(from: decoder))
        case "chatLine": self = .chatLine(try ChatLine(from: decoder))
        case "opponentGone": self = .opponentGone(try OpponentGone(from: decoder))
        default: self = .unknown(type: type)
        }
    }

    /// True once the status says the game is over, false while it is created or started, nil for a line with no status.
    public var isFinal: Bool? {
        let status: String
        switch self {
        case .gameFull(let full): status = full.state.status
        case .gameState(let state): status = state.status
        case .chatLine, .opponentGone, .unknown: return nil
        }
        return !["created", "started"].contains(status)
    }
}

public struct FinishedPlayer: Codable, Sendable, Hashable {
    public struct User: Codable, Sendable, Hashable {
        public var id: String
        public var name: String
    }
    public var user: User?
    public var rating: Int?
    public var ratingDiff: Int?
    public var aiLevel: Int?
}

public struct OpeningInfo: Codable, Sendable, Hashable {
    public var eco: String
    public var name: String
    public var ply: Int
}

/// A game from the user game export, as ndjson. Clocks are in centiseconds and moves are SAN.
public struct FinishedGame: Codable, Sendable, Hashable {
    public struct Players: Codable, Sendable, Hashable {
        public var white: FinishedPlayer
        public var black: FinishedPlayer
    }
    public var id: String
    public var rated: Bool
    public var variant: String
    public var speed: String
    public var perf: String?
    public var createdAt: Int64
    public var lastMoveAt: Int64
    public var status: String
    public var source: String?
    public var players: Players
    public var winner: PlayerColor?
    public var moves: String?
    public var opening: OpeningInfo?
    public var clocks: [Int]?
}

public struct SeekReceipt: Codable, Sendable, Hashable {
    public var id: String
}
