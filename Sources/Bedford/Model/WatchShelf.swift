import Foundation
import Review
import Rules

/// This month's games in Watch: a pure function of the library, the year and the month.
enum WatchShelf {
    static let size = 12

    /// The library in one fixed order that mixes the eras evenly. Each month reads the next twelve along it, so no
    /// game comes back until the walk has gone all the way round.
    static func walk(_ games: [(id: String, era: String)]) -> [String] {
        var eras: [String] = []
        var byEra: [String: [String]] = [:]
        for game in games {
            if byEra[game.era] == nil { eras.append(game.era) }
            byEra[game.era, default: []].append(game.id)
        }
        var keyed: [(key: Double, era: Int, id: String)] = []
        for (eraIndex, era) in eras.enumerated() {
            let ids = (byEra[era] ?? []).sorted { (stableHash($0), $0) < (stableHash($1), $1) }
            for (index, id) in ids.enumerated() {
                keyed.append(((Double(index) + 0.5) / Double(ids.count), eraIndex, id))
            }
        }
        return keyed.sorted { ($0.key, $0.era, $0.id) < ($1.key, $1.era, $1.id) }.map(\.id)
    }

    /// The month's twelve, in the library's own order. A library of twelve or fewer is shown whole.
    static func pick(_ games: [(id: String, era: String)], year: Int, month: Int) -> [String] {
        guard games.count > size else { return games.map(\.id) }
        let walk = walk(games)
        let count = walk.count
        let start = (((year * 12 + month - 1) * size) % count + count) % count
        let chosen = Set((0..<size).map { walk[(start + $0) % count] })
        return games.map(\.id).filter(chosen.contains)
    }

    static func month(of date: Date, calendar: Calendar = .current) -> (year: Int, month: Int) {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return (parts.year ?? 2000, parts.month ?? 1)
    }

    /// FNV-1a, because Swift's own hash changes with every launch and the shelf must not.
    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}

/// A game the player chose to keep, with its score, so it stays even if the library drops it.
public struct KeptGame: Codable, Hashable, Sendable {
    public var id: String
    public var pgn: String

    public init(id: String, pgn: String) {
        self.id = id
        self.pgn = pgn
    }
}

/// Where kept games live between launches. The demo has none and keeps them in memory.
public protocol KeptStore: Sendable {
    func read() -> [KeptGame]
    func write(_ games: [KeptGame])
}

/// One small JSON file.
public struct KeptFile: KeptStore {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static var standard: KeptFile {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return KeptFile(url: support.appendingPathComponent("Bedford").appendingPathComponent("kept-games.json"))
    }

    private struct Envelope: Codable {
        var version = 1
        var games: [KeptGame]
    }

    public func read() -> [KeptGame] {
        guard let data = try? Data(contentsOf: url), let held = try? JSONDecoder().decode(Envelope.self, from: data)
        else { return [] }
        return held.games
    }

    public func write(_ games: [KeptGame]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Envelope(games: games)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// A finished game as plain text: its name on one line, then its moves.
enum GameText {
    static let results: Set<String> = ["1-0", "0-1", "1/2-1/2"]

    /// The place, unless the score gives a web address there, and otherwise the event.
    static func place(_ tags: [String: String]) -> String? {
        func known(_ name: String) -> String? {
            guard let value = tags[name]?.trimmingCharacters(in: .whitespaces), !value.isEmpty, value != "?" else { return nil }
            return value
        }
        if let site = known("Site"), !site.contains("://") { return site }
        return known("Event")
    }

    /// "Anderssen v Kieseritzky, London 1851". `players` is the title as Moves shows it.
    static func name(players: String, record: GameRecord) -> String {
        let year = Library.year(record).map(String.init)
        let where_ = [place(record.tags), year].compactMap { $0 }.joined(separator: " ")
        return where_.isEmpty ? players : players + ", " + where_
    }

    /// Numbered moves on one line, with the result at the end when the score has one.
    static func moves(_ record: GameRecord) -> String {
        var tokens: [String] = []
        for (index, recorded) in record.moves.enumerated() {
            let before = record.positions[index]
            if before.sideToMove == .white {
                tokens.append("\(before.fullMoveNumber).")
            } else if index == 0 {
                tokens.append("\(before.fullMoveNumber)...")
            }
            tokens.append(recorded.san)
        }
        if let result = record.tags["Result"], results.contains(result) { tokens.append(result) }
        return tokens.joined(separator: " ")
    }

    static func text(players: String, record: GameRecord) -> String {
        name(players: players, record: record) + "\n" + moves(record)
    }
}
