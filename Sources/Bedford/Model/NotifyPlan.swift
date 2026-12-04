import Foundation

/// One notice for the system to show. Its `id` names the thing it reports, so a later notice replaces an earlier one.
public struct Announcement: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable { case move, challenge, result }

    public var kind: Kind
    public var target: String
    public var text: String

    public var id: String { Self.id(kind, target) }
    static func id(_ kind: Kind, _ target: String) -> String { kind.rawValue + "." + target }
}

public struct NotifyGame: Sendable, Hashable {
    public var id: String
    public var opponent: String
    /// True only for a game Bedford can play, so a notice always has a board to open.
    public var isMyTurn: Bool
    public var lastMove: String?

    public init(id: String, opponent: String, isMyTurn: Bool, lastMove: String? = nil) {
        self.id = id
        self.opponent = opponent
        self.isMyTurn = isMyTurn
        self.lastMove = lastMove
    }
}

public enum GameOutcome: Sendable, Hashable { case won, lost, drawn, aborted }

public enum NotifyEvent: Sendable, Hashable {
    case started(NotifyGame)
    /// `status` is the name Lichess gives: mate, resign, outoftime and so on.
    case finished(id: String, opponent: String?, outcome: GameOutcome, status: String)
    case challenged(id: String, by: String, terms: String)
    case challengeGone(id: String)
}

public struct NotifyPlan: Sendable, Hashable {
    public var post: [Announcement] = []
    /// Notice ids that no longer hold, such as a move the player has since answered.
    public var withdraw: [String] = []
}

/// Decides what to announce from the list before and after a read, and from each event. It never touches the system.
public struct NotifyPlanner: Sendable {
    private var primed = false
    private var told: Set<String> = []

    public init() {}

    /// The next read is a first read again, as after signing in.
    public mutating func reset() {
        primed = false
        told = []
    }

    public mutating func read(before: [NotifyGame], after: [NotifyGame], isActive: Bool) -> NotifyPlan {
        var plan = NotifyPlan()
        let was = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for game in after where game.isMyTurn {
            let old = was[game.id]
            let isNews = old == nil || old?.isMyTurn == false || old?.lastMove != game.lastMove
            if isNews, primed, !isActive { plan.post.append(Self.move(game)) }
        }
        let waiting = Set(after.filter(\.isMyTurn).map(\.id))
        plan.withdraw = before.filter { $0.isMyTurn && !waiting.contains($0.id) }.map { Announcement.id(.move, $0.id) }
        primed = true
        return plan
    }

    public mutating func event(_ event: NotifyEvent, before: [NotifyGame], isActive: Bool) -> NotifyPlan {
        var plan = NotifyPlan()
        switch event {
        case .started(let game):
            // The stream replays every game when it opens. A game already known to wait on the player is not news.
            let known = before.first { $0.id == game.id }?.isMyTurn == true
            if game.isMyTurn, !known, primed, !isActive { plan.post.append(Self.move(game)) }
        case .finished(let id, let opponent, let outcome, let status):
            plan.withdraw = [Announcement.id(.move, id)]
            let name = opponent ?? before.first { $0.id == id }?.opponent ?? "your opponent"
            let notice = Announcement(kind: .result, target: id, text: Self.result(outcome, against: name, status: status))
            if once(notice.id), primed, !isActive { plan.post.append(notice) }
        case .challenged(let id, let name, let terms):
            let notice = Announcement(kind: .challenge, target: id, text: "\(name) challenges you: \(terms)")
            if once(notice.id), primed, !isActive { plan.post.append(notice) }
        case .challengeGone(let id):
            plan.withdraw = [Announcement.id(.challenge, id)]
        }
        return plan
    }

    /// True the first time. A notice seen while the player was looking counts as told.
    private mutating func once(_ id: String) -> Bool { told.insert(id).inserted }

    static func move(_ game: NotifyGame) -> Announcement {
        Announcement(kind: .move, target: game.id, text: "Your move against \(game.opponent)")
    }

    static func result(_ outcome: GameOutcome, against name: String, status: String) -> String {
        let how: String
        switch status {
        case "mate": how = " by mate"
        case "resign": how = " by resignation"
        case "outoftime", "timeout": how = " on time"
        case "stalemate": how = " by stalemate"
        default: how = ""
        }
        switch outcome {
        case .won: return "You won against \(name)" + how
        case .lost: return "You lost to \(name)" + how
        case .drawn: return "Draw against \(name)" + how
        case .aborted: return "The game against \(name) was aborted"
        }
    }
}

public enum BadgePlan {
    public static func label(needingMove count: Int) -> String? { count > 0 ? String(count) : nil }
}
