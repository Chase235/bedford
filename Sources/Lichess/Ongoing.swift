import Foundation

/// A game in progress from the export by ids. The playing list gives only the player's own time left (lila's
/// `Pov.remainingSeconds`), so the opponent's deadline is made from the last move's time and the days per move.
public struct OngoingGame: Codable, Sendable, Hashable {
    public var id: String
    public var lastMoveAt: Int64
    public var daysPerTurn: Int?
    public var initialFen: String?
    /// SAN, space separated. Lichess holds back the last three plies of a game in progress, keeping at least five.
    public var moves: String?

    public init(id: String, lastMoveAt: Int64, daysPerTurn: Int? = nil, initialFen: String? = nil, moves: String? = nil) {
        self.id = id
        self.lastMoveAt = lastMoveAt
        self.daysPerTurn = daysPerTurn
        self.initialFen = initialFen
        self.moves = moves
    }

    public var deadline: Date? {
        guard let daysPerTurn, daysPerTurn > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(lastMoveAt) / 1000 + Double(daysPerTurn) * 86_400)
    }

    public var sans: [String] { moves?.split(separator: " ").map(String.init) ?? [] }

    public static func page(ndjson body: Data) -> [OngoingGame] {
        let decoder = JSONDecoder()
        return body.split(separator: 0x0A).filter { !$0.allSatisfy { $0 == 0x20 || $0 == 0x0D } }.compactMap {
            try? decoder.decode(OngoingGame.self, from: Data($0))
        }
    }
}

extension LichessClient {
    /// Up to 300 games in one request, through the queue. No clocks, evaluations or opening.
    public func ongoing(ids: [String]) async throws -> [OngoingGame] {
        let ids = Array(ids.prefix(ArchivePlan.idsPerRequest))
        guard !ids.isEmpty else { return [] }
        let body = try await send(
            "POST", "/api/games/export/_ids",
            query: [("moves", "true"), ("clocks", "false"), ("evals", "false"), ("opening", "false")],
            plain: ids.joined(separator: ","), accept: "application/x-ndjson"
        )
        return OngoingGame.page(ndjson: body)
    }
}
