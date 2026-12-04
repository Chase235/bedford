import Foundation
import Game
import Lichess

/// The player the opponent card is about, and the speed of the game or challenge that names them.
public struct OpponentSubject: Sendable, Hashable {
    public var name: String
    /// A Lichess perf key such as "rapid", or nil when the speed is not known.
    public var speed: String?
}

/// What the opponent card draws. Every line is a number or a fact about a person: no game, no position, no opening.
public struct OpponentReport: Sendable, Hashable {
    public struct Line: Sendable, Hashable {
        public var label: String
        public var value: String
    }

    public var name: String
    public var lines: [Line] = []
    public var failure: String?

    /// The card as one sentence run, for VoiceOver.
    public var spoken: String {
        ([name] + lines.map { "\($0.label): \($0.value)" } + (failure.map { [$0] } ?? [])).joined(separator: ". ")
    }
}

extension OpponentReport {
    static func make(
        user: UserProfile, status: UserStatus?, table: Crosstable?, me: String, speed: String?
    ) -> OpponentReport {
        var report = OpponentReport(name: [user.title, user.username].compactMap { $0 }.joined(separator: " "))
        func rating(_ key: String) -> String? {
            guard let perf = user.perfs?[key], let rating = perf.rating else { return nil }
            return perf.prov == true ? "\(rating), provisional" : String(rating)
        }
        if let speed, speed != "correspondence", let value = rating(speed) {
            report.lines.append(Line(label: "\(Self.speedName(speed)) rating", value: value))
        }
        if let value = rating("correspondence") { report.lines.append(Line(label: "Correspondence rating", value: value)) }
        if let games = user.count?.all { report.lines.append(Line(label: "Games played", value: games.formatted(Self.grouped))) }
        if let joined = user.createdAt { report.lines.append(Line(label: "Joined", value: Self.month(joined))) }
        if user.disabled == true {
            report.lines.append(Line(label: "Account", value: "Closed"))
        } else if let status {
            report.lines.append(Line(label: "Online", value: status.online == true ? "Yes" : "No"))
        }
        if let table { report.lines.append(Line(label: "Score between you", value: score(table, me: me, user: user))) }
        return report
    }

    private static let grouped = IntegerFormatStyle<Int>.number.locale(Locale(identifier: "en_US"))

    private static func score(_ table: Crosstable, me: String, user: UserProfile) -> String {
        guard table.nbGames > 0, let mine = table.score(of: me), let theirs = table.score(of: user.id) else {
            return "No finished games yet"
        }
        let games = table.nbGames == 1 ? "1 game" : "\(table.nbGames.formatted(grouped)) games"
        return "You \(points(mine)), \(user.username) \(points(theirs)), over \(games)"
    }

    static func points(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func speedName(_ key: String) -> String {
        key == "ultraBullet" ? "Ultrabullet" : key.prefix(1).uppercased() + key.dropFirst()
    }

    /// Month and year in UTC, so a card reads the same on every Mac.
    static func month(_ milliseconds: Int64) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let parts = calendar.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(milliseconds) / 1000))
        let names = [
            "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
            "November", "December",
        ]
        guard let month = parts.month, let year = parts.year, names.indices.contains(month - 1) else { return "" }
        return "\(names[month - 1]) \(year)"
    }
}

extension AppModel {
    /// The opponent of the open game, or with no game open the first challenge waiting. Nil for the Lichess AI,
    /// an anonymous player and a game on this Mac, who have no public data.
    public var opponentSubject: OpponentSubject? {
        if case .game = surface {
            guard let snap = snapshot, open?.isLocal == false, snap.kind != .local,
                  let other = snap.players[snap.playerSide.opposite], Self.isNamedPlayer(other.name)
            else { return nil }
            return OpponentSubject(name: other.name, speed: Self.speed(of: snap.timeControl))
        }
        guard surface == .overview, let row = list.rows.first(where: { $0.kind == .challenge }),
              Self.isNamedPlayer(row.opponent)
        else { return nil }
        return OpponentSubject(name: row.opponent, speed: row.isRealTime ? Self.speed(inWords: row.words) : "correspondence")
    }

    nonisolated static func isNamedPlayer(_ name: String) -> Bool {
        !name.isEmpty && name != "Anonymous" && name != "Anyone" && !name.hasPrefix("Lichess AI level")
    }

    /// Lichess's own rule: the clock's start plus forty increments, in seconds.
    nonisolated static func speed(seconds: Int) -> String {
        switch seconds {
        case ..<30: "ultraBullet"
        case ..<180: "bullet"
        case ..<480: "blitz"
        case ..<1500: "rapid"
        default: "classical"
        }
    }

    nonisolated static func speed(of control: TimeControl) -> String? {
        switch control {
        case .correspondence: return "correspondence"
        case .realTime(let initial, let increment):
            return speed(seconds: Int(initial.components.seconds) + 40 * Int(increment.components.seconds))
        case .none: return nil
        }
    }

    /// A challenge row keeps its clock as Lichess shows it, such as "10+5" or "½+0".
    nonisolated static func speed(inWords words: String) -> String? {
        guard let clock = words.components(separatedBy: " · ").last else { return nil }
        let parts = clock.split(separator: "+")
        guard parts.count == 2, let increment = Int(parts[1]) else { return nil }
        let fractions: [String: Double] = ["¼": 0.25, "½": 0.5, "¾": 0.75]
        guard let minutes = Double(parts[0]) ?? fractions[String(parts[0])] else { return nil }
        return speed(seconds: Int(minutes * 60) + 40 * increment)
    }

    /// Reads the three public pages about a player. Presence and the score are extras, so the card stands
    /// without them, and a failure on the first read comes back as words.
    public func readOpponent(_ subject: OpponentSubject) async -> OpponentReport {
        do {
            let user = try await client.user(subject.name)
            let status = try? await client.status(of: user.id)
            let table = username.isEmpty ? nil : try? await client.crosstable(username, user.id)
            return .make(user: user, status: status, table: table, me: username, speed: subject.speed)
        } catch {
            return OpponentReport(name: subject.name, failure: Words.failure(error))
        }
    }
}
