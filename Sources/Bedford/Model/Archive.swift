import Foundation
import Lichess

public enum ArchiveResult: String, Sendable, Hashable {
    case won, lost, drew
}

/// One line of the archive. It carries a name, a result and a date, and no move or position, so the list can be
/// shown while a game is in progress, as the Finished group is.
public struct ArchiveRow: Sendable, Hashable, Identifiable {
    public var id: String
    public var opponent: String
    public var result: ArchiveResult
    public var side: PlayerColor
    public var speed: String
    public var endedAt: Int64
    public var date: String
    public var year: Int

    public var detail: String { [result.rawValue, side.rawValue, speed, date].joined(separator: " · ") }
    public var spoken: String { "\(opponent), \(result.rawValue), \(side.rawValue), \(speed), \(date)" }

    init(_ game: FinishedGame, me: String, zone: TimeZone) {
        let lower = me.lowercased()
        let white = game.players.white
        let mineIsWhite = white.user?.id == lower || white.user?.name.lowercased() == lower
        let other = mineIsWhite ? game.players.black : white
        id = game.id
        opponent = other.user?.name ?? other.aiLevel.map { "Lichess AI level \($0)" } ?? "Anonymous"
        let mine: PlayerColor = mineIsWhite ? .white : .black
        side = mine
        result = game.winner.map { $0 == mine ? .won : .lost } ?? .drew
        speed = game.speed
        endedAt = game.lastMoveAt
        date = Self.day(ms: game.lastMoveAt, zone: zone)
        year = Self.parts(ms: game.lastMoveAt, zone: zone).year
    }

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func parts(ms: Int64, zone: TimeZone) -> (year: Int, month: Int, day: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let found = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(ms) / 1000))
        return (found.year ?? 0, found.month ?? 1, found.day ?? 1)
    }

    static func day(ms: Int64, zone: TimeZone) -> String {
        let (year, month, day) = parts(ms: ms, zone: zone)
        return "\(day) \(months[max(1, min(12, month)) - 1]) \(year)"
    }
}

/// What the store wrote beside the games: how far the fill reached, and which games were in progress when last seen.
public struct ArchiveState: Codable, Sendable, Hashable {
    public var holdings = ArchiveHoldings()
    public var watching: Set<String> = []

    public init(holdings: ArchiveHoldings = ArchiveHoldings(), watching: Set<String> = []) {
        self.holdings = holdings
        self.watching = watching
    }
}

/// The finished games held for one account, newest first by the day they ended.
struct Archive: Sendable {
    private(set) var games: [String: FinishedGame] = [:]
    private(set) var rows: [ArchiveRow] = []
    var state = ArchiveState()

    /// Keeps the finished games it does not hold yet and returns them, for the store to write.
    mutating func add(_ page: [FinishedGame], me: String, zone: TimeZone = .current) -> [FinishedGame] {
        var fresh: [FinishedGame] = []
        for game in page where game.isFinished && games[game.id] == nil {
            games[game.id] = game
            rows.append(ArchiveRow(game, me: me, zone: zone))
            fresh.append(game)
        }
        if !fresh.isEmpty { rows.sort { ($0.endedAt, $0.id) > ($1.endedAt, $1.id) } }
        return fresh
    }
}

/// The words typed in the field. "won", "lost", "drew", "white", "black" and a year filter. Any other word must be
/// part of the opponent's name.
struct ArchiveQuery: Sendable, Hashable {
    var result: ArchiveResult?
    var side: PlayerColor?
    var year: Int?
    var names: [String] = []

    init(_ text: String) {
        for word in text.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init) {
            if let found = ArchiveResult(rawValue: word) {
                result = found
            } else if let found = PlayerColor(rawValue: word) {
                side = found
            } else if word.count == 4, let number = Int(word), (1990...2999).contains(number) {
                year = number
            } else {
                names.append(word)
            }
        }
    }

    func matches(_ row: ArchiveRow) -> Bool {
        if let result, row.result != result { return false }
        if let side, row.side != side { return false }
        if let year, row.year != year { return false }
        let name = row.opponent.lowercased()
        return names.allSatisfy { name.contains($0) }
    }
}

/// The rows the card shows for a query, and the selection among them.
struct ArchiveList: Sendable, Equatable {
    private(set) var all: [ArchiveRow]
    private(set) var rows: [ArchiveRow]
    private(set) var selection = 0
    private(set) var scrollOffset = 0
    private(set) var visibleRows: Int
    var query = "" { didSet { if query != oldValue { filter(keeping: nil) } } }

    init(rows: [ArchiveRow], visibleRows: Int = 8) {
        all = rows
        self.rows = rows
        self.visibleRows = max(1, visibleRows)
    }

    var visible: ArraySlice<ArchiveRow> { rows[scrollOffset..<min(rows.count, scrollOffset + visibleRows)] }
    var selected: ArchiveRow? { rows.indices.contains(selection) ? rows[selection] : nil }

    /// New games arrive while the card is open. The selected game stays selected.
    mutating func replace(_ rows: [ArchiveRow]) {
        guard rows != all else { return }
        all = rows
        filter(keeping: selected?.id)
    }

    mutating func move(by delta: Int) {
        guard !rows.isEmpty else { return }
        select(max(0, min(rows.count - 1, selection + delta)))
    }

    mutating func select(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        selection = index
        if index < scrollOffset { scrollOffset = index }
        if index >= scrollOffset + visibleRows { scrollOffset = index - visibleRows + 1 }
    }

    /// A short window shows fewer rows. The selected game stays in view.
    mutating func show(_ count: Int) {
        guard count != visibleRows, count > 0 else { return }
        visibleRows = count
        scrollOffset = max(0, min(scrollOffset, rows.count - count))
        select(selection)
    }

    mutating func scroll(by delta: Int) {
        scrollOffset = max(0, min(max(0, rows.count - visibleRows), scrollOffset + delta))
        select(max(scrollOffset, min(scrollOffset + visibleRows - 1, selection)))
    }

    private mutating func filter(keeping id: String?) {
        let wanted = ArchiveQuery(query)
        rows = all.filter { wanted.matches($0) }
        selection = 0
        scrollOffset = 0
        if let id, let index = rows.firstIndex(where: { $0.id == id }) { select(index) }
    }
}
