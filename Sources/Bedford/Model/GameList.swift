import FairPlay
import Foundation
import Lichess
import Rules

/// The four forms of the state mark (spec/02). No mark uses the accent.
public enum StateMark: Sendable, Hashable {
    case ring, filledDot, smallDot, dash
}

/// Where a row sits. A row keeps its group between rebuilds, whatever a read says about its state.
public enum RowGroup: Int, Sendable, Hashable, CaseIterable, Comparable {
    case challenges, yourMove, waiting, seeking, finished

    public static func < (a: RowGroup, b: RowGroup) -> Bool { a.rawValue < b.rawValue }

    public var title: String {
        switch self {
        case .challenges: "Challenges"
        case .yourMove: "Your move"
        case .waiting: "Waiting"
        case .seeking: "Seeking"
        case .finished: "Finished"
        }
    }
}

public enum RowKind: Sendable, Hashable {
    case game, challenge, seek, finished
}

/// What one row of the rail, or one tile of the overview, draws.
public struct GameRow: Identifiable, Sendable, Hashable {
    public let id: String
    public var kind: RowKind
    public var group: RowGroup
    public var mark: StateMark?
    public var opponent: String
    public var opponentRating: Int?
    /// The second line's words without the time, such as "your move" or "1-0 · mate".
    public var words: String
    /// When the player's clock runs out, from the list's seconds and the moment it was read.
    public var deadline: ContinuousClock.Instant?
    public var isRealTime: Bool
    public var position: Position?
    public var lastMove: Move?
    /// The side the player has, which is the side at the bottom of a small board.
    public var side: Side
    public var isYourMove: Bool
    /// False when Bedford cannot play it. The row is dimmed and the second line says to open it on lichess.org.
    public var isPlayable: Bool
    public var canAnswer: Bool { kind == .challenge }
    public var isEnded: Bool

    public var opensInApp: Bool { (kind == .game && isPlayable) || kind == .finished }
    public var needsMove: Bool { kind == .game && isYourMove && isPlayable && !isEnded }

    public func timeLeft(at now: ContinuousClock.Instant) -> String? {
        guard let deadline, !isEnded else { return nil }
        let remaining = max(.zero, now.duration(to: deadline))
        return isRealTime ? TimeText.realTime(remaining) : TimeText.correspondence(remaining)
    }

    public func secondLine(at now: ContinuousClock.Instant) -> String {
        guard isPlayable || kind != .game else { return "Open on lichess.org" }
        if let time = timeLeft(at: now) { return words + " · " + time }
        return words
    }
}

/// One game from the list or the event stream, in the shape the model works with.
struct ListedGame: Sendable, Hashable {
    var id: String
    var side: Side
    var opponent: String
    var rating: Int?
    var position: Position?
    var lastMove: Move?
    var isRealTime: Bool
    var isMyTurn: Bool
    var deadline: ContinuousClock.Instant?
    var secondsLeft: Int?
    var readAt: ContinuousClock.Instant
    var isPlayable: Bool
    var rated: Bool

    static func unplayable(speed: String, variant: String) -> Bool {
        variant != "standard" || ["ultraBullet", "bullet"].contains(speed)
    }

    init(_ game: NowPlayingGame, readAt: ContinuousClock.Instant) {
        id = game.gameId
        side = Side(rawValue: game.color.rawValue) ?? .white
        opponent = Self.name(game.opponent)
        rating = game.opponent.rating
        position = Self.readPosition(game.fen)
        lastMove = Self.readLastMove(game.lastMove, after: Self.readPosition(game.fen))
        isRealTime = game.speed != "correspondence"
        isMyTurn = game.isMyTurn
        secondsLeft = game.secondsLeft
        deadline = game.secondsLeft.map { readAt.advanced(by: .seconds($0)) }
        self.readAt = readAt
        isPlayable = !Self.unplayable(speed: game.speed, variant: game.variant.key)
        rated = game.rated
    }

    init?(_ info: GameEventInfo, readAt: ContinuousClock.Instant) {
        guard let color = info.color else { return nil }
        id = info.gameId
        side = Side(rawValue: color.rawValue) ?? .white
        opponent = info.opponent.map(Self.name) ?? "Opponent"
        rating = info.opponent?.rating
        let after = info.fen.flatMap(Self.readPosition)
        position = after
        lastMove = info.lastMove.flatMap { Self.readLastMove($0, after: after) }
        let speed = info.speed ?? "correspondence"
        isRealTime = speed != "correspondence"
        isMyTurn = info.isMyTurn ?? (side == .white)
        secondsLeft = info.secondsLeft
        deadline = info.secondsLeft.map { readAt.advanced(by: .seconds($0)) }
        self.readAt = readAt
        isPlayable = info.compat?.board != false && !Self.unplayable(speed: speed, variant: info.variant?.key ?? "standard")
        rated = info.rated ?? false
    }

    /// The squares the last move left and reached. A castle that arrives as the king onto its rook is read as the
    /// king's own step, so the right squares are tinted.
    private static func readLastMove(_ text: String, after position: Position?) -> Move? {
        guard let move = Move(uci: text) else { return nil }
        guard let position, let squares = UCI.squares(of: text, after: position) else { return move }
        return Move(from: squares.from, to: squares.to, promotion: move.promotion)
    }

    private static func name(_ opponent: Opponent) -> String {
        if let level = opponent.ai { return "Lichess AI level \(level)" }
        return opponent.username ?? opponent.id ?? "Anonymous"
    }

    /// An empty board, as a blindfold account returns, reads as nil.
    private static func readPosition(_ fen: String) -> Position? {
        guard let position = Position(fen: fen), !position.pieces.isEmpty else { return nil }
        return position
    }

    func row(group: RowGroup? = nil, ended: String? = nil) -> GameRow {
        let mine = isMyTurn
        let mark: StateMark
        let words: String
        if let ended {
            mark = .dash
            words = ended
        } else {
            mark = isRealTime ? .filledDot : (mine ? .ring : .smallDot)
            words = mine ? "your move" : "their move"
        }
        return GameRow(
            id: id, kind: .game, group: group ?? (mine ? .yourMove : .waiting), mark: mark, opponent: opponent,
            opponentRating: rating, words: words, deadline: ended == nil ? deadline : nil, isRealTime: isRealTime,
            position: position, lastMove: lastMove, side: side, isYourMove: mine && ended == nil,
            isPlayable: isPlayable, isEnded: ended != nil
        )
    }
}

/// Words and score for a finished game, as the Finished group and a row that just ended show them.
enum ResultText {
    static func line(status: String, winner: PlayerColor?) -> String {
        let reason: String
        switch status {
        case "mate": reason = "mate"
        case "resign": reason = "resigned"
        case "outoftime", "timeout": reason = "time"
        case "draw": reason = "draw"
        case "stalemate": reason = "stalemate"
        case "aborted", "noStart": return "aborted"
        case "cheat": reason = "rule violation"
        case "insufficientMaterialClaim": reason = "insufficient material"
        case "variantEnd": reason = "variant end"
        default: reason = "ended"
        }
        let score = winner == .white ? "1-0" : winner == .black ? "0-1" : "½-½"
        return score + " · " + reason
    }
}

/// The list of games as the rail and the overview draw it, and the rules that keep its order (spec/02).
///
/// Rows keep their order. A read changes marks and second lines in place. The order is rebuilt on launch, on the
/// refresh command and when the player sends a move. New games and challenges join the end of their group.
struct GameList: Sendable {
    private(set) var rows: [GameRow] = []
    /// The games in progress in the server's urgency order, as last read, with events applied.
    private(set) var playing: [ListedGame] = []
    private(set) var finished: [String: FinishedGame] = [:]
    private var listed: [String: ListedGame] = [:]

    /// Lichess can delete a game without an event, so a game missing from a read says so until the order is rebuilt.
    static let vanished = "no longer in progress"

    var games: [ListedGame] { playing }

    mutating func clear() { self = GameList() }

    /// Applies a read. `rebuild` re-sorts the rows. Otherwise each row changes where it stands.
    mutating func apply(read list: [ListedGame], rebuild: Bool) {
        playing = list
        listed = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if rebuild {
            self.rebuild()
            return
        }
        for index in rows.indices where rows[index].kind == .game {
            let id = rows[index].id
            let group = rows[index].group
            if rows[index].isEnded, rows[index].words != Self.vanished { continue }
            if let game = listed[id] {
                rows[index] = game.row(group: group)
            } else if !rows[index].isEnded {
                rows[index] = endedRow(rows[index], words: Self.vanished)
            }
        }
        for game in list where !rows.contains(where: { $0.id == game.id }) {
            insertAtEnd(game.row())
        }
    }

    mutating func rebuild() {
        let ended = rows.filter { $0.kind == .game && $0.isEnded && $0.words != Self.vanished }
        let challenges = rows.filter { $0.group == .challenges }
        let seeks = rows.filter { $0.group == .seeking }
        let oldFinished = rows.filter { $0.kind == .finished }
        let mine = playing.filter { $0.isMyTurn }.map { $0.row(group: .yourMove) }
        let theirs = playing.filter { !$0.isMyTurn }.map { $0.row(group: .waiting) }
        rows = challenges + mine + theirs + seeks + ended.map { var row = $0; row.group = .finished; return row } + oldFinished
    }

    /// The player sent a move in `id`, so it now waits for the other side, and the order is rebuilt.
    mutating func sentMove(in id: String) {
        guard let index = playing.firstIndex(where: { $0.id == id }) else { return }
        playing[index].isMyTurn = false
        listed[id] = playing[index]
        rebuild()
    }

    mutating func setFinished(_ games: [FinishedGame], me: String) {
        let lower = me.lowercased()
        for game in games {
            finished[game.id] = game
            let mineIsWhite = game.players.white.user?.id == lower || game.players.white.user?.name.lowercased() == lower
            let other = mineIsWhite ? game.players.black : game.players.white
            let name = other.user?.name ?? other.aiLevel.map { "Lichess AI level \($0)" } ?? "Anonymous"
            let row = GameRow(
                id: game.id, kind: .finished, group: .finished, mark: .dash, opponent: name,
                opponentRating: other.rating, words: ResultText.line(status: game.status, winner: game.winner),
                deadline: nil, isRealTime: game.speed != "correspondence", position: nil, lastMove: nil,
                side: mineIsWhite ? .white : .black, isYourMove: false, isPlayable: true, isEnded: true
            )
            if !rows.contains(where: { $0.id == row.id }) { rows.append(row) }
        }
    }

    // Events

    mutating func gameStarted(_ game: ListedGame) {
        if let index = playing.firstIndex(where: { $0.id == game.id }) { playing[index] = game } else { playing.append(game) }
        listed[game.id] = game
        if let index = rows.firstIndex(where: { $0.id == game.id }) {
            rows[index] = game.row(group: rows[index].group)
        } else {
            removeFirstSeek(realTime: game.isRealTime)
            insertAtEnd(game.row())
        }
    }

    /// A result moves the row to the head of Finished at once. It is the server's action on the player's own game, not
    /// a reorder the player did not cause, so it does not break the rule that rows keep their places (P3).
    mutating func gameFinished(id: String, words: String) {
        playing.removeAll { $0.id == id }
        listed[id] = nil
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        var ended = endedRow(rows.remove(at: index), words: words)
        ended.group = .finished
        rows.insert(ended, at: rows.firstIndex { $0.group == .finished } ?? rows.endIndex)
    }

    mutating func challengeArrived(_ row: GameRow) {
        if let index = rows.firstIndex(where: { $0.id == row.id }) { rows[index] = row } else { insertAtEnd(row) }
    }

    mutating func markUnplayable(_ id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].isPlayable = false
        if let game = playing.firstIndex(where: { $0.id == id }) { playing[game].isPlayable = false }
    }

    mutating func remove(id: String) {
        rows.removeAll { $0.id == id }
    }

    mutating func addSeek(_ row: GameRow) {
        if !rows.contains(where: { $0.id == row.id }) { insertAtEnd(row) }
    }

    func row(_ id: String) -> GameRow? { rows.first { $0.id == id } }

    /// The games that need a move, in the server's urgency order and whatever the rows show.
    var needingMove: [String] {
        playing.filter { $0.isMyTurn && $0.isPlayable }.map(\.id)
    }

    func next(after current: String?, reversed: Bool = false) -> String? {
        let ids = reversed ? needingMove.reversed() : needingMove
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else { return ids.first }
        let others = ids.count - (ids.contains(current) ? 1 : 0)
        guard others > 0 else { return nil }
        return ids[(index + 1) % ids.count]
    }

    /// Rows that Cmd-1 to Cmd-9 open, in the order the rail shows them.
    var shortcutRows: [GameRow] { rows.filter(\.opensInApp) }

    var count: Int { playing.count }

    private func endedRow(_ row: GameRow, words: String) -> GameRow {
        var ended = row
        ended.mark = .dash
        ended.words = words
        ended.deadline = nil
        ended.isYourMove = false
        ended.isEnded = true
        return ended
    }

    private mutating func removeFirstSeek(realTime: Bool) {
        if let index = rows.firstIndex(where: { $0.kind == .seek && $0.isRealTime == realTime })
            ?? rows.firstIndex(where: { $0.kind == .seek }) {
            rows.remove(at: index)
        }
    }

    private mutating func insertAtEnd(_ row: GameRow) {
        if let last = rows.lastIndex(where: { $0.group == row.group }) {
            rows.insert(row, at: last + 1)
        } else if let after = rows.lastIndex(where: { $0.group < row.group }) {
            rows.insert(row, at: after + 1)
        } else {
            rows.insert(row, at: 0)
        }
    }
}
