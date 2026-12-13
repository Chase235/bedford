import Foundation

/// Times are creation times in milliseconds: the export's `since`, `until` and `sort` all act on creation.
public struct ArchiveHoldings: Codable, Sendable, Hashable {
    public var newestCreatedAt: Int64?
    public var oldestCreatedAt: Int64?
    public var isFilled: Bool

    public init(newestCreatedAt: Int64? = nil, oldestCreatedAt: Int64? = nil, isFilled: Bool = false) {
        self.newestCreatedAt = newestCreatedAt
        self.oldestCreatedAt = oldestCreatedAt
        self.isFilled = isFilled
    }
}

public enum ArchiveStep: Sendable, Hashable {
    case fill(until: Int64?)
    /// Games that left the list were created before the newest held, so `since` cannot find them.
    case ended(ids: [String])
    case newer(since: Int64)

    public var method: String {
        if case .ended = self { return "POST" }
        return "GET"
    }

    public func path(username: String) -> String {
        if case .ended = self { return "/api/games/export/_ids" }
        return "/api/games/user/\(username)"
    }

    /// No `color`, `rated`, `analysed` or `perfType`: each sends the export through the search index, where a date
    /// means the last move. No `opening`, `evals`, `accuracy` or `literate`, so the archive holds no book and no engine.
    public var query: [(String, String)] {
        let max = ("max", String(ArchivePlan.pageSize))
        switch self {
        case .fill(let until):
            return [max, ("sort", "dateDesc")] + (until.map { [("until", String($0))] } ?? [])
        case .newer(let since):
            return [max, ("sort", "dateAsc"), ("since", String(since))]
        case .ended:
            return []
        }
    }

    public var body: String? {
        if case .ended(let ids) = self { return ids.joined(separator: ",") }
        return nil
    }
}

public struct ArchivePlan: Sendable, Hashable {
    /// At sixty games a second for the account's own games, a page is a little over three seconds of stream.
    public static let pageSize = 200
    public static let idsPerRequest = 300

    public private(set) var holdings: ArchiveHoldings
    public private(set) var ended: Set<String>
    public private(set) var stillInProgress: Set<String> = []
    private var isCurrent = false

    public init(holdings: ArchiveHoldings, ended: Set<String> = []) {
        self.holdings = holdings
        self.ended = ended
    }

    public func next() -> ArchiveStep? {
        if !holdings.isFilled { return .fill(until: holdings.oldestCreatedAt.map { $0 + 1 }) }
        if !ended.isEmpty { return .ended(ids: Array(ended.sorted().prefix(Self.idsPerRequest))) }
        if isCurrent { return nil }
        return holdings.newestCreatedAt.map { .newer(since: $0) } ?? .fill(until: nil)
    }

    /// `until` and `since` both reach into what is held, so a page with nothing `fresh` ends its pass. `lines` is how
    /// many games Lichess sent, the unreadable ones included, so a page short only by those is not taken as the last.
    public mutating func took(_ step: ArchiveStep, page: [FinishedGame], fresh: Int, lines: Int? = nil) {
        let finished = page.filter(\.isFinished)
        if let low = finished.map(\.createdAt).min() {
            holdings.oldestCreatedAt = min(holdings.oldestCreatedAt ?? low, low)
        }
        if let high = finished.map(\.createdAt).max() {
            holdings.newestCreatedAt = max(holdings.newestCreatedAt ?? high, high)
        }
        let isLastPage = (lines ?? page.count) < Self.pageSize || fresh == 0
        switch step {
        case .fill:
            if holdings.isFilled { isCurrent = isLastPage }
            holdings.isFilled = isLastPage
        case .ended(let ids):
            ended.subtract(ids)
            stillInProgress.formUnion(page.filter { $0.status == "started" || $0.status == "created" }.map(\.id))
        case .newer:
            isCurrent = isLastPage
        }
    }
}

extension FinishedGame {
    /// The export counts a game finished from mate upward. An aborted game is not kept.
    public var isFinished: Bool { !["created", "started", "aborted"].contains(status) }

    /// Reads ndjson, skipping blank lines. One game Bedford cannot read is left out and counted, so it never stops a sync.
    public static func page(ndjson body: Data) -> (games: [FinishedGame], unreadable: Int) {
        let decoder = JSONDecoder()
        let lines = body.split(separator: 0x0A).filter { !$0.allSatisfy { $0 == 0x20 || $0 == 0x0D } }
        let games = lines.compactMap { try? decoder.decode(FinishedGame.self, from: Data($0)) }
        return (games, lines.count - games.count)
    }
}
