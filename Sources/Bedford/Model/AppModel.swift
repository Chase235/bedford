import AppKit
import Board
import Design
import FairPlay
import Foundation
import Game
import Lichess
import Observation
import Review
import Rules
import Telemetry

/// What the main area shows.
public enum Surface: Sendable, Hashable {
    case overview
    case game(String)
    case review(String)
    case watch(String)
    case puzzle(String)

    /// The screen's name for analytics, without the game or puzzle it shows.
    var screenName: String {
        switch self {
        case .overview: "overview"
        case .game: "game"
        case .review: "review"
        case .watch: "watch"
        case .puzzle: "puzzle"
        }
    }
}

/// The rail's three views.
public enum RailView: Sendable, Hashable {
    case games, watch, puzzles, journeys
}

public enum WindowMode: Sendable, Hashable {
    case windowed, calm
}

/// What the foot of the rail says about the list.
public struct ListStatus: Sendable, Hashable {
    public var lastRead: ContinuousClock.Instant?
    public var failure: String?
    public var isTruncated = false
    /// Games in the last read that Bedford could not read. Any of them may be in progress.
    public var unreadable = 0

    public static let staleAfter = Duration.seconds(300)

    public func isStale(at now: ContinuousClock.Instant) -> Bool {
        guard let lastRead else { return true }
        return failure != nil || lastRead.duration(to: now) >= Self.staleAfter
    }

    public func foot(at now: ContinuousClock.Instant) -> String {
        guard let lastRead else { return failure ?? "The list has not been read yet." }
        let age = TimeText.age(lastRead.duration(to: now))
        if failure != nil { return "Could not read the list. Last read \(age). Cmd-R tries again." }
        if isStale(at: now) { return "List read \(age). Cmd-R reads it again." }
        return "List read \(age)"
    }

    /// Lichess returns fifty games at most, so a list of exactly fifty may be only part of the account.
    public var limitNote: String? {
        isTruncated ? "Lichess returns fifty games at most, so some of yours may not show." : nil
    }
}

public enum ViewRequest: Sendable, Hashable {
    case newGame, palette, settings
    case chat, note, opponent, findGame, findFamous
    case journeysOpening
}

public enum ReadTrigger: Sendable, Hashable {
    case launch, focus, refresh, timer, event, permit

    var rebuildsOrder: Bool { self == .launch || self == .refresh }
}

/// The one model the views observe. It holds no view and draws nothing.
@MainActor @Observable
public final class AppModel {
    // Collaborators

    @ObservationIgnored let client: LichessClient
    @ObservationIgnored public let lock: FairPlayLock
    @ObservationIgnored let clock: AppClock
    @ObservationIgnored let services: AppServices
    @ObservationIgnored let factory: any GameFactory
    @ObservationIgnored let config: LichessConfig
    public let isDemo: Bool

    // What the views read

    public internal(set) var session: SessionState = .signedOut(notice: nil)
    /// False until launch has read the token and asked Lichess, while `session` still holds its starting value.
    public internal(set) var sessionKnown = false
    var list = GameList()
    public internal(set) var listStatus = ListStatus()
    public internal(set) var surface: Surface = .overview {
        didSet {
            if case .puzzle = surface {} else if puzzles.run != nil { puzzles.clear() }
            if surface == .overview, boardSwaps == 0 { leaveFocus() }
            if surface.screenName != oldValue.screenName { Telemetry.screen(surface.screenName) }
        }
    }
    /// One board and nothing else (spec/09-features/focus.md).
    public internal(set) var focusIsOn = false
    /// Openings under way. Each closes one board before the next, and focus stays on between the two.
    @ObservationIgnored var boardSwaps = 0
    public var railView: RailView = .games
    public internal(set) var boardThemes: [String: BoardTheme] = [:]
    public internal(set) var defaultBoardTheme: BoardTheme = .slate
    public internal(set) var pieceSet: PieceSet = .bedford
    @ObservationIgnored var pendingBoardTheme: BoardTheme?
    public var gamesChip: GamesChip = .all
    public var watchChip: WatchChip = .thisMonth
    public internal(set) var play: PlayState?
    public internal(set) var replay: ReplayState?
    public let puzzles = PuzzleDesk()
    public let journeys = JourneyDesk()
    public internal(set) var library: [LibraryRow] = []
    /// Why the library is closed, or nil when the lock would grant a viewing permit. A library position is drawn only
    /// when this is nil, so a game in progress never sees a finished position beside it.
    public internal(set) var libraryRefusal: Refusal? = .unknown("no list read yet")
    /// Words for something that went wrong or changed, drawn in the rail's foot until the next command.
    public internal(set) var notice: String? {
        didSet { if let notice, notice != oldValue { Telemetry.capture(.noticeShown(text: notice)) } }
    }
    /// The words for a file that would not open, drawn in the rail's foot until the player does something else.
    public internal(set) var fileNotice: String?
    public internal(set) var viewRequest: ViewRequest?
    public internal(set) var soundIsOn = true
    public internal(set) var dockBadgeIsOn = true
    public internal(set) var menuBarIsOn = false
    public internal(set) var isFullScreen = false
    public internal(set) var railIsHidden = false
    public internal(set) var recordIsHidden = false
    @ObservationIgnored let defaults: UserDefaults?
    @ObservationIgnored let seen: SeenPlies
    static let sidebarHiddenKey = "bedford.sidebarHidden"
    static let movesHiddenKey = "bedford.movesHidden"
    public internal(set) var windowIsVisible = false

    // Held, and not drawn

    @ObservationIgnored var lastLockUpdate: (knowledge: Knowledge, learnedAt: ContinuousClock.Instant)?
    @ObservationIgnored var timerTask: Task<Void, Never>?
    @ObservationIgnored var eventsTask: Task<Void, Never>?
    @ObservationIgnored var lockTask: Task<Void, Never>?
    @ObservationIgnored var cloudFollower: CloudFollower?
    @ObservationIgnored var seekTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var isReading = false
    @ObservationIgnored var queuedRead: ReadTrigger?
    @ObservationIgnored var started = false
    @ObservationIgnored var playingCountHint = 0
    @ObservationIgnored var username = ""

    @ObservationIgnored var open: OpenGame?
    @ObservationIgnored var snapshot: GameSnapshot?
    @ObservationIgnored var lookBack = LookBack()
    @ObservationIgnored var typedText = ""
    @ObservationIgnored var flipped = false
    @ObservationIgnored var statusNote: String?
    /// The note a press on the board or the next action clears. Other notes stay until the game changes.
    @ObservationIgnored var transientNote: String?
    /// A draw offer or a takeback request the status line is to ask about. The stage takes it.
    public internal(set) var askRequest: GameActionKind?
    /// True while the status line asks whether to leave a game against the engine.
    public internal(set) var leaveAsk = false
    @ObservationIgnored var leaveAgain: (@MainActor () async -> Void)?
    @ObservationIgnored var leaveIsAgreed = false
    @ObservationIgnored var reviewNotice: String?
    public internal(set) var words = WordsState()
    @ObservationIgnored var wordsFeed: Task<Void, Never>?
    @ObservationIgnored var openGeneration = 0
    @ObservationIgnored var localCount = 0
    @ObservationIgnored var tried = TriedLines()

    @ObservationIgnored var replaySession: ReplaySession?
    @ObservationIgnored var permitDeadlineTask: Task<Void, Never>?
    @ObservationIgnored var permitWakeAt: ContinuousClock.Instant?
    @ObservationIgnored var permitRenewal: Task<Bool, Never>?
    /// A test seam: runs between a viewing permit being issued and the replay opening on it.
    @ObservationIgnored var afterPermitIssued: (@MainActor () async -> Void)?
    @ObservationIgnored var readWaiters: [CheckedContinuation<Void, Never>] = []
    /// Games the event stream started and ended while a list read was in flight. The response was built before them.
    @ObservationIgnored var evaluateAgainAfterRead = false
    @ObservationIgnored var startedDuringRead: [String: ListedGame]?
    @ObservationIgnored var finishedDuringRead: Set<String> = []
    @ObservationIgnored var afterReadFetched: (@MainActor () async -> Void)?
    @ObservationIgnored var libraryGames: WatchLibrary?
    @ObservationIgnored let notify = NotifyDesk()
    @ObservationIgnored public let archive = ArchiveKeeper()
    @ObservationIgnored var practiceMakerOverride: (any PracticeOpponentMaker)?

    // The Watch shelf (AppModel+WatchShelf)

    /// Kept games, in the order they were kept.
    public internal(set) var kept: [LibraryRow] = []
    /// This month's games, by id, chosen when the library loads.
    public internal(set) var shelf: [String] = []
    @ObservationIgnored var keptGames: [KeptGame] = []
    @ObservationIgnored var keptStore: (any KeptStore)?
    /// A test seam: where Copy game puts its text.
    @ObservationIgnored var copyText: @MainActor (String) -> Void = GamePasteboard.write

    /// How often the list is read while the window is visible. The hidden rate is in AppModel+Notify.
    public static let readInterval = Duration.seconds(300)
    /// A focus read within this long of the last read is skipped, so switching windows does not hammer Lichess.
    public static let focusThrottle = Duration.seconds(15)

    init(
        client: LichessClient, lock: FairPlayLock, clock: AppClock = .system, services: AppServices,
        isDemo: Bool = false, config: LichessConfig = LichessConfig(), defaults: UserDefaults? = nil,
        kept: (any KeptStore)? = nil
    ) {
        self.defaults = defaults
        seen = SeenPlies(defaults: defaults)
        keptStore = kept
        self.client = client
        self.lock = lock
        self.clock = clock
        self.services = services
        self.isDemo = isDemo
        self.config = config
        factory = services.games ?? LiveGameFactory(client: client, lock: lock, now: clock.now)
        railIsHidden = defaults?.bool(forKey: Self.sidebarHiddenKey) ?? false
        recordIsHidden = defaults?.bool(forKey: Self.movesHiddenKey) ?? false
        loadBoardThemes()
        puzzles.load(defaults)
        journeys.load(defaults)
        words.chatIsOn = !(defaults?.bool(forKey: Self.chatOffKey) ?? false)
        readSwitches()
    }

    // Derived, for the views

    public var rows: [GameRow] { list.rows }

    public var groups: [(group: RowGroup, rows: [GameRow])] {
        RowGroup.allCases.compactMap { group in
            let inGroup = list.rows.filter { $0.group == group }
            return inGroup.isEmpty ? nil : (group, inGroup)
        }
    }

    /// The rows Cmd-1 to Cmd-9 open, in the order the rail shows them.
    public var shortcutRows: [GameRow] { list.shortcutRows }

    /// The name the rail's foot shows: "Demo" in the demo, the account name otherwise.
    public var accountLabel: String? {
        if isDemo { return "Demo" }
        if case .signedIn(let name) = session { return name }
        return nil
    }

    public var isSignedIn: Bool {
        if case .signedIn = session { return true }
        return false
    }

    var canRead: Bool {
        switch session {
        case .signedIn, .unreachable: true
        case .signedOut, .signingIn: false
        }
    }

    public var isListTimerRunning: Bool { timerTask != nil }
    public var gamesNeedingMove: Int { list.needingMove.count }

    /// Calm is the sidebar hidden and nothing else. Full screen does not change it.
    public var mode: WindowMode { railIsHidden ? .calm : .windowed }
    public var railIsShown: Bool { !railIsHidden && !focusIsOn }
    /// Moves is wanted: a game is open, the sidebar shows and the player has not put Moves away. The sidebar's own
    /// height can still draw it hidden.
    public var recordIsShown: Bool { railIsShown && !recordIsHidden && surface != .overview }

    /// Calm drops ratings and taken pieces from the strips.
    public var stripsShowDetails: Bool { mode == .windowed && !focusIsOn }

    public func footLine(at now: ContinuousClock.Instant) -> String { listStatus.foot(at: now) }

    // Launch

    /// Reads the token, the account and the list, and opens the streams. Called once, by the app delegate.
    public func start() async {
        await startSession()
        await loadLibrary()
    }

    /// The part of launch the first frame needs: the account, the list and the streams. The library of games waits
    /// until the window has drawn, and the delegate asks for it then.
    public func startSession() async {
        guard !started else { return }
        started = true
        let changes = await lock.changes()
        lockTask = Task { [weak self] in
            for await _ in changes { await self?.withdrawEndedPermits() }
        }
        if let cloud = services.cloud { cloudFollower = await cloud.follow(lock) }
        await establishSession()
    }

    func establishSession() async {
        defer { sessionKnown = true }
        do {
            let account = try await client.account()
            username = account.username
            playingCountHint = account.count?.playing ?? 0
            session = .signedIn(name: account.username)
            journeys.lichessPuzzles = account.perfs?["puzzle"]
            await afterSignIn()
        } catch LichessError.notSignedIn {
            session = .signedOut(notice: nil)
            await tell(.signedOut)
        } catch LichessError.unauthorized {
            await endSession(notice: Words.failure(LichessError.unauthorized))
        } catch let error as KeychainError {
            // No token can be read, so nothing can be asked of Lichess. The lock stays shut, as a token may still exist.
            session = .signedOut(notice: Words.failure(error))
            await tell(.unknown("the Keychain refused"))
        } catch {
            session = .unreachable
            notice = Words.failure(error)
            await tell(.unknown("Lichess could not be reached"))
        }
    }

    func afterSignIn() async {
        await readList(.launch)
        await readFinished()
        startArchiveSync()
        startEvents()
        reconcileTimer()
    }

    func endSession(notice words: String?) async {
        await closeGame()
        closeReplay(announcing: nil)
        eventsTask?.cancel()
        eventsTask = nil
        for task in seekTasks.values { task.cancel() }
        seekTasks = [:]
        try? await client.signOut()
        session = .signedOut(notice: words)
        list.clear()
        tried.lines = [:]
        listStatus = ListStatus()
        username = ""
        journeys.lichessPuzzles = nil
        surface = .overview
        reconcileTimer()
        await tell(.signedOut)
    }

    // Session

    /// Signs in through Lichess. `.createAccount` opens Lichess's sign-up form first, and the new account comes back
    /// through the same return link.
    public func signIn(start: SignInStart = .signIn) async {
        guard case .signedOut = session else { return }
        session = .signingIn
        Telemetry.capture(.signinStarted(provider: .lichess))
        do {
            let grant = try await services.signIn.authorize(config: config, start: start)
            await tell(.unknown("signing in"))
            try await client.completeSignIn(
                code: grant.code, verifier: grant.verifier, state: grant.state, expectedState: grant.expectedState
            )
            let account = try await client.account()
            username = account.username
            playingCountHint = account.count?.playing ?? 0
            journeys.lichessPuzzles = account.perfs?["puzzle"]
            session = .signedIn(name: account.username)
            Telemetry.capture(.signinCompleted(provider: .lichess))
            await afterSignIn()
        } catch SignInError.cancelled {
            Telemetry.capture(.signinEnded(outcome: "cancelled"))
            session = .signedOut(notice: nil)
            await tell(.signedOut)
        } catch {
            let words = (error as? SignInError).flatMap { error -> String? in
                if case .failed(let text) = error { return text }
                return nil
            } ?? Words.failure(error)
            Telemetry.capture(.signinEnded(outcome: "failed"))
            session = .signedOut(notice: words)
            await tell(.signedOut)
        }
    }

    /// Ends a sign-in that is waiting on Lichess. Sign in comes back with no notice.
    public func cancelSignIn() async {
        guard session == .signingIn else { return }
        await services.signIn.cancel()
    }

    /// A Lichess return link from the browser. It finishes the sign-in that is waiting. One that
    /// arrives after that sign-in ended, as after a relaunch, cannot be used, and the player is told to sign in again.
    @discardableResult
    public func openSignInLink(_ link: URL) async -> Bool {
        if session == .signingIn { return await services.signIn.deliver(link) }
        if case .signedOut = session {
            Telemetry.capture(.signinEnded(outcome: "late_link"))
            session = .signedOut(notice: Words.lateSignIn)
        }
        return false
    }

    public func signOut() async {
        guard !isDemo, isSignedIn || session == .unreachable else { return }
        if asksBeforeLeaving({ [self] in await signOut() }) { return }
        await endSession(notice: nil)
    }

    // The window

    /// The window became visible or hidden. One list timer exists: every five minutes while it is visible, and every
    /// ten while it is hidden with notifications on.
    public func setWindowVisible(_ visible: Bool) {
        let wasVisible = windowIsVisible
        windowIsVisible = visible
        reconcileTimer()
        armPermitDeadline()
        // Hidden, nothing was read. A list that turned old in that time is read the moment the window shows.
        if visible, !wasVisible, canRead, listStatus.isStale(at: clock.now()) { Task { await readList(.focus) } }
    }

    /// The window became key, and the list is read again.
    public func windowDidBecomeKey() async {
        if let last = listStatus.lastRead, listStatus.failure == nil, last.duration(to: clock.now()) < Self.focusThrottle {
            return
        }
        await readList(.focus)
    }

    public func setFullScreen(_ on: Bool) { isFullScreen = on }

    public func toggleRail() {
        railIsHidden.toggle()
        defaults?.set(railIsHidden, forKey: Self.sidebarHiddenKey)
        if railIsHidden { hintSidebarHidden() }
    }

    public func toggleRecord() {
        recordIsHidden.toggle()
        defaults?.set(recordIsHidden, forKey: Self.movesHiddenKey)
    }

    func reconcileTimer() {
        let rate = listReadRate
        if rate == notify.rate, (rate == nil) == (timerTask == nil) { return }
        timerTask?.cancel()
        timerTask = nil
        notify.rate = rate
        guard let rate else { return }
        let clock = self.clock
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await rate.sleep(on: clock) } catch { return }
                guard !Task.isCancelled else { return }
                await self?.readList(.timer)
            }
        }
    }

    // The lock

    func tell(_ knowledge: Knowledge, at instant: ContinuousClock.Instant? = nil) async {
        let learned = instant ?? clock.now()
        lastLockUpdate = (knowledge, learned)
        await lock.update(knowledge, at: learned)
        await withdrawEndedPermits()
    }

    /// Passes what the list holds now, with the instant it was last read, so an event never makes an old list look fresh.
    func tellList() async {
        let infos = list.games.map { GameInProgress(id: $0.id, position: $0.position, isRealTime: $0.isRealTime) }
        let truncated = list.count >= 50
        pruneTriedLines()
        // A game Bedford could not read may be in progress, so the list is not known and the lock stays shut.
        if listStatus.unreadable > 0 {
            await tell(.unknown("a game could not be read"), at: listStatus.lastRead ?? clock.now())
            return
        }
        await tell(.known(games: infos, truncated: truncated), at: listStatus.lastRead ?? clock.now())
    }

    // The list

    /// Reads the list of games in progress. A read changes marks and second lines in place. Launch and the refresh
    /// command also rebuild the order.
    public func readList(_ trigger: ReadTrigger) async {
        if case .unreachable = session {
            await establishSession()
            return
        }
        guard canRead else { return }
        if isReading {
            if queuedRead == nil || trigger.rebuildsOrder { queuedRead = trigger }
            return
        }
        isReading = true
        var next: ReadTrigger? = trigger
        while let current = next {
            queuedRead = nil
            await readOnce(current)
            next = queuedRead
        }
        isReading = false
        let waiting = readWaiters
        readWaiters = []
        for waiter in waiting { waiter.resume() }
    }

    /// Reads the list and returns once a read that began after this call has landed. A signed out player has no list.
    public func readListAndWait(_ trigger: ReadTrigger) async {
        guard canRead || session == .unreachable else { return }
        if isReading {
            await readList(trigger)
            await withCheckedContinuation { readWaiters.append($0) }
        } else {
            await readList(trigger)
        }
    }

    /// True on the task that is reading or applying a read. Anything it awaits may ask for a permit, and must not wait
    /// for the read it belongs to.
    @TaskLocal static var inReadChain = false
    @TaskLocal static var inRenewal = false

    /// A task that outlives the call that made it must not carry that call's place in a read or a renewal, or it
    /// would skip the fresh read a later permit needs.
    static func apart(_ body: @escaping @MainActor @Sendable () async -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            await $inReadChain.withValue(false) { await $inRenewal.withValue(false) { await body() } }
        }
    }

    private func readOnce(_ trigger: ReadTrigger) async {
        await Self.$inReadChain.withValue(true) { await self.readOnceBody(trigger) }
    }

    private func readOnceBody(_ trigger: ReadTrigger) async {
        let sentAt = clock.now()
        startedDuringRead = [:]
        finishedDuringRead = []
        defer { startedDuringRead = nil }
        do {
            let snapshot = try await client.playingSnapshot()
            if let hook = afterReadFetched {
                afterReadFetched = nil
                await hook()
            }
            // The read is as old as its request: a response says nothing of games that began after it was asked for.
            let learned = sentAt
            var games = snapshot.list.nowPlaying.map { ListedGame($0, readAt: learned) }
                .filter { !finishedDuringRead.contains($0.id) }
            let missed = (startedDuringRead ?? [:]).values.filter { started in !games.contains { $0.id == started.id } }
            games += missed.sorted { $0.id < $1.id }
            planNotices(before: list.games, after: games, trigger: trigger)
            let known = Set(list.rows.map(\.id))
            list.apply(read: games, rebuild: trigger.rebuildsOrder)
            if games.count < 50, snapshot.list.unreadable == 0 { seen.keep(only: Set(games.map(\.id))) }
            claimPendingTheme(newIDs: list.rows.filter { $0.kind == .game && !known.contains($0.id) }.map(\.id))
            applyListClock()
            listStatus = ListStatus(lastRead: learned, failure: nil, isTruncated: games.count >= 50)
            listStatus.unreadable = snapshot.list.unreadable
            if snapshot.list.unreadable > 0 {
                notice = "Lichess listed a game Bedford could not read. Open it on lichess.org."
            }
            await tellList()
        } catch LichessError.unauthorized {
            await endSession(notice: Words.failure(LichessError.unauthorized))
        } catch {
            listStatus.failure = Words.failure(error)
            await tell(.unknown("the last read failed"))
        }
    }

    func readFinished() async {
        guard canRead, !username.isEmpty else { return }
        do {
            let finished = try await client.finishedGames(max: 10)
            list.setFinished(finished, me: username)
            let me = username
            Task { [weak self] in await self?.journeys.scan(finished, me: me) }
        } catch LichessError.unauthorized {
            await endSession(notice: Words.failure(LichessError.unauthorized))
        } catch {
            notice = Words.failure(error)
        }
    }

    /// Read again on the refresh command. Rebuilds the order.
    public func refresh() async { await readList(.refresh) }

    // The event stream

    func startEvents() {
        eventsTask?.cancel()
        let client = self.client
        eventsTask = Task { [weak self] in
            let stream = await client.eventsReopening()
            do {
                for try await event in stream { await self?.handle(event) }
            } catch LichessError.unauthorized {
                // An ended token may show here first. On a task of its own, as ending the session cancels this one.
                Task { [weak self] in await self?.endSession(notice: Words.failure(LichessError.unauthorized)) }
            } catch {
                self?.notice = Words.failure(error)
            }
        }
    }

    func handle(_ event: LichessEvent) async {
        guard canRead else { return }
        let learned = listStatus.lastRead ?? clock.now()
        planNotices(for: event)
        switch event {
        case .gameStart(let info):
            guard let game = ListedGame(info, readAt: learned) else {
                await readList(.event)
                return
            }
            list.gameStarted(game)
            startedDuringRead?[game.id] = game
            finishedDuringRead.remove(game.id)
            await tellList()
        case .gameFinish(let info):
            startedDuringRead?[info.gameId] = nil
            if startedDuringRead != nil { finishedDuringRead.insert(info.gameId) }
            list.gameFinished(
                id: info.gameId, words: ResultText.line(status: info.status?.name ?? "ended", winner: info.winner)
            )
            await tellList()
            await readFinished()
            startArchiveSync(ended: info.gameId)
        case .challenge(let challenge, let compat):
            list.challengeArrived(challengeRow(challenge, compat: compat))
        case .challengeCanceled(let challenge):
            list.remove(id: challenge.id)
        case .challengeDeclined(let challenge):
            list.remove(id: challenge.id)
            notice = "\(challenge.destUser?.name ?? "The player") declined your challenge."
        case .unknown:
            break
        }
    }

    private func challengeRow(_ challenge: Challenge, compat: Compat?) -> GameRow {
        let outgoing = challenge.direction == "out" || challenge.challenger.id == username.lowercased()
        let time: String
        switch challenge.timeControl {
        case .clock(_, _, let show): time = show
        case .correspondence(let days): time = days == 1 ? "1 day per move" : "\(days) days per move"
        case .unlimited: time = "no clock"
        }
        let terms = (challenge.rated ? "rated" : "casual") + " · " + time
        let other = outgoing ? (challenge.destUser?.name ?? "Anyone") : challenge.challenger.name
        let rating = outgoing ? challenge.destUser?.rating : challenge.challenger.rating
        return GameRow(
            id: challenge.id, kind: outgoing ? .seek : .challenge, group: outgoing ? .seeking : .challenges,
            mark: outgoing ? .smallDot : nil, opponent: other, opponentRating: rating,
            words: outgoing ? "waiting for an answer · " + terms : "challenge · " + terms, deadline: nil,
            isRealTime: challenge.speed != "correspondence", position: nil, lastMove: nil, side: .white,
            isYourMove: false, isPlayable: compat?.board != false, isEnded: false
        )
    }

    public func acceptChallenge(id: String) async {
        do {
            try await client.acceptChallenge(id: id)
            list.remove(id: id)
        } catch {
            notice = Words.failure(error)
        }
    }

    public func declineChallenge(id: String) async {
        do {
            try await client.declineChallenge(id: id)
            list.remove(id: id)
        } catch {
            notice = Words.failure(error)
        }
    }

    /// Withdraws a real-time seek that is held open. Lichess lets a board token cancel no other.
    public func cancelSeek(id: String) {
        seekTasks[id]?.cancel()
        seekTasks[id] = nil
        list.remove(id: id)
    }
}
