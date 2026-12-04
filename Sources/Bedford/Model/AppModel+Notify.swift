import Foundation
import Lichess
import Observation

/// What the app posts notices through. The demo and the bare executable have none.
@MainActor
public protocol Notifier: AnyObject {
    /// Asks the system, which shows its prompt the first time only. True when notices may be posted.
    func requestPermission() async -> Bool
    func post(_ announcement: Announcement)
    func withdraw(_ ids: [String])
}

/// How often the list timer reads, and how late the system may run it.
public struct ReadRate: Sendable, Hashable {
    public var every: Duration
    public var tolerance: Duration

    func sleep(on clock: AppClock) async throws {
        if tolerance > .zero { try await clock.sleepLoosely(every, tolerance) } else { try await clock.sleep(every) }
    }
}

@MainActor @Observable
public final class NotifyDesk {
    public internal(set) var isOn = false
    @ObservationIgnored var planner = NotifyPlanner()
    @ObservationIgnored var notifier: (any Notifier)?
    /// True while the app is in front with its window showing, when the list itself tells the player.
    @ObservationIgnored var isWatched: @MainActor () -> Bool = { false }
    @ObservationIgnored var rate: ReadRate?
    @ObservationIgnored var quietUntil: ContinuousClock.Instant?
}

extension AppModel {
    /// How often the list is read while the window is hidden and notifications are on.
    public static let hiddenReadInterval = Duration.seconds(600)
    public static let hiddenReadTolerance = Duration.seconds(60)
    /// The event stream opens by replaying what is already pending, so events this soon after a launch read are not news.
    public static let launchQuiet = Duration.seconds(30)
    static let notificationsKey = "bedford.notifications"

    public var notificationsOn: Bool { notify.isOn }

    /// The one list timer's rate, or nil when it should not run. Hidden, it runs only for notifications.
    public var listReadRate: ReadRate? {
        guard canRead else { return nil }
        if windowIsVisible { return ReadRate(every: Self.readInterval, tolerance: .zero) }
        return notify.isOn ? ReadRate(every: Self.hiddenReadInterval, tolerance: Self.hiddenReadTolerance) : nil
    }

    /// The demo takes no notifier, so it never asks and never posts.
    public func installNotifier(_ notifier: (any Notifier)?, isWatched: @escaping @MainActor () -> Bool) {
        notify.isWatched = isWatched
        if !isDemo { notify.notifier = notifier }
        notify.isOn = defaults?.bool(forKey: Self.notificationsKey) ?? false
        reconcileTimer()
    }

    /// The Settings row. On asks the system the first time, and stays off when the system says no.
    public func setNotifications(_ on: Bool) async {
        var allowed = on
        if on, let notifier = notify.notifier { allowed = await notifier.requestPermission() }
        if on, !allowed { notice = "Notifications are off for Bedford in System Settings." }
        notify.isOn = allowed
        defaults?.set(allowed, forKey: Self.notificationsKey)
        reconcileTimer()
    }

    /// A notice was clicked. A game in progress opens. A challenge or a result is already in the list.
    public func openAnnounced(_ target: String) async {
        guard let row = list.row(target), row.kind == .game, !row.isEnded else { return }
        await openGame(id: target)
    }

    func planNotices(before: [ListedGame], after: [ListedGame], trigger: ReadTrigger) {
        if trigger == .launch {
            notify.planner.reset()
            notify.quietUntil = clock.now().advanced(by: Self.launchQuiet)
        }
        carry(notify.planner.read(
            before: before.map(NotifyGame.init), after: after.map(NotifyGame.init), isActive: notify.isWatched()))
    }

    func planNotices(for event: LichessEvent) {
        guard let event = notifyEvent(event) else { return }
        let settling = notify.quietUntil.map { clock.now() < $0 } ?? true
        carry(notify.planner.event(event, before: list.games.map(NotifyGame.init), isActive: settling || notify.isWatched()))
    }

    // The planner runs whatever the setting, so turning it on never announces old news.
    private func carry(_ plan: NotifyPlan) {
        guard notify.isOn, let notifier = notify.notifier else { return }
        if !plan.withdraw.isEmpty { notifier.withdraw(plan.withdraw) }
        for announcement in plan.post { notifier.post(announcement) }
    }

    private func notifyEvent(_ event: LichessEvent) -> NotifyEvent? {
        switch event {
        case .gameStart(let info):
            return ListedGame(info, readAt: clock.now()).map { .started(NotifyGame($0)) }
        case .gameFinish(let info):
            let status = info.status?.name ?? "ended"
            let outcome: GameOutcome
            if ["aborted", "noStart"].contains(status) {
                outcome = .aborted
            } else if let winner = info.winner, let mine = info.color ?? list.row(info.gameId).map({ $0.side == .white ? .white : .black }) {
                outcome = winner == mine ? .won : .lost
            } else {
                outcome = .drawn
            }
            let name = info.opponent.flatMap { $0.username ?? $0.id }
            return .finished(id: info.gameId, opponent: name, outcome: outcome, status: status)
        case .challenge(let challenge, _):
            guard challenge.direction != "out", challenge.challenger.id != username.lowercased() else { return nil }
            let terms: String
            switch challenge.timeControl {
            case .clock(_, _, let show): terms = show
            case .correspondence(let days): terms = days == 1 ? "1 day per move" : "\(days) days per move"
            case .unlimited: terms = "no clock"
            }
            return .challenged(id: challenge.id, by: challenge.challenger.name, terms: terms)
        case .challengeCanceled(let challenge), .challengeDeclined(let challenge):
            return .challengeGone(id: challenge.id)
        case .unknown:
            return nil
        }
    }
}

extension NotifyGame {
    init(_ game: ListedGame) {
        self.init(
            id: game.id, opponent: game.opponent, isMyTurn: game.isMyTurn && game.isPlayable, lastMove: game.lastMove?.uci)
    }
}
