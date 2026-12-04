import Rules
import Synchronization

/// A counter that every permit reads, so isValid needs no actor hop.
fileprivate final class LockEpoch: Sendable {
    private let value = Atomic<Int>(0)
    private let waiters = Mutex<[Int: CheckedContinuation<Void, Never>]>([:])
    private let tickets = Atomic<Int>(0)
    let now: @Sendable () -> ContinuousClock.Instant

    init(now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.now = now
    }

    var current: Int { value.load(ordering: .acquiring) }

    func advance() {
        value.add(1, ordering: .acquiringAndReleasing)
        let woken = waiters.withLock { waiters -> [CheckedContinuation<Void, Never>] in
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        for waiter in woken { waiter.resume() }
    }

    /// Returns once the epoch has moved past `issued`, or when the caller is cancelled.
    func wait(past issued: Int) async {
        let ticket = tickets.add(1, ordering: .relaxed).newValue
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let ready = waiters.withLock { waiters -> Bool in
                    if current != issued || Task.isCancelled { return true }
                    waiters[ticket] = continuation
                    return false
                }
                if ready { continuation.resume() }
            }
        } onCancel: {
            let gone = waiters.withLock { $0.removeValue(forKey: ticket) }
            gone?.resume()
        }
    }

    /// One timer set for the age limit, not a poll. A cancelled caller wakes it early.
    func sleep(until deadline: ContinuousClock.Instant) async {
        let left = deadline - now()
        guard left > .zero else { return }
        try? await Task.sleep(for: left)
    }

    func waitForEnd(issuedAt: Int, deadline: ContinuousClock.Instant?) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.wait(past: issuedAt) }
            if let deadline { group.addTask { await self.sleep(until: deadline) } }
            await group.next()
            group.cancelAll()
        }
    }
}

/// Permission to ask the cloud or the engine about one position. Only the lock makes one.
public struct EvaluationPermit: Sendable {
    public let position: Position
    private let epoch: LockEpoch
    private let issuedAt: Int
    /// When the list that justified this permit passes its age limit. Read only, and nil when there is no limit.
    public let deadline: ContinuousClock.Instant?

    fileprivate init(position: Position, epoch: LockEpoch, deadline: ContinuousClock.Instant?) {
        self.position = position
        self.epoch = epoch
        self.issuedAt = epoch.current
        self.deadline = deadline
    }

    /// False once the standing set changes or the list that justified the permit passes its age limit.
    public var isValid: Bool {
        epoch.current == issuedAt && deadline.map { epoch.now() < $0 } != false
    }

    /// Time left before the age limit, or nil when there is none. Zero once it has passed.
    public var timeToDeadline: Duration? {
        deadline.map { max(.zero, $0 - epoch.now()) }
    }

    /// Returns when this permit ends, by a change of the standing set or by its age limit, and sleeps until then.
    /// It also returns when the caller is cancelled.
    public func untilEnded() async {
        await epoch.waitForEnd(issuedAt: issuedAt, deadline: deadline)
    }
}

/// Permission to open one finished game or one library game. Only the lock makes one.
public struct ViewingPermit: Sendable {
    public let record: GameRecord
    private let epoch: LockEpoch
    private let issuedAt: Int
    /// When the list that justified this permit passes its age limit. Read only, and nil when there is no limit.
    public let deadline: ContinuousClock.Instant?

    fileprivate init(record: GameRecord, epoch: LockEpoch, deadline: ContinuousClock.Instant?) {
        self.record = record
        self.epoch = epoch
        self.issuedAt = epoch.current
        self.deadline = deadline
    }

    public var isValid: Bool {
        epoch.current == issuedAt && deadline.map { epoch.now() < $0 } != false
    }

    /// Time left before the age limit, or nil when there is none. Zero once it has passed.
    public var timeToDeadline: Duration? {
        deadline.map { max(.zero, $0 - epoch.now()) }
    }

    /// Returns when this permit ends, by a change of the standing set or by its age limit, and sleeps until then.
    /// It also returns when the caller is cancelled.
    public func untilEnded() async {
        await epoch.waitForEnd(issuedAt: issuedAt, deadline: deadline)
    }
}

/// Permission to run the engine as an opponent on this Mac. Only the lock makes one. Under the position and Lichess
/// policies it stands beside correspondence games in progress, and the game asks `allows` before each engine move.
public struct PracticePermit: Sendable {
    private let epoch: LockEpoch
    private let issuedAt: Int
    private let check: @Sendable (Position) async -> Bool
    /// When the list that justified this permit passes its age limit. Read only, and nil when there is no limit.
    public let deadline: ContinuousClock.Instant?

    fileprivate init(epoch: LockEpoch, deadline: ContinuousClock.Instant?, check: @escaping @Sendable (Position) async -> Bool) {
        self.epoch = epoch
        self.issuedAt = epoch.current
        self.deadline = deadline
        self.check = check
    }

    /// False when the position stands within two plies of a game in progress, or the permit has ended.
    public func allows(_ position: Position) async -> Bool {
        guard isValid else { return false }
        return await check(position)
    }

    public var isValid: Bool {
        epoch.current == issuedAt && deadline.map { epoch.now() < $0 } != false
    }

    /// Returns when this permit ends, by a change of the standing set or by its age limit, and sleeps until then.
    /// It also returns when the caller is cancelled.
    public func untilEnded() async {
        await epoch.waitForEnd(issuedAt: issuedAt, deadline: deadline)
    }
}

/// The lock of spec/08. It holds the position of every game in progress and issues the two permits.
///
/// Review calls `update` before it asks for the first permit of a review, so the list it relies on is fresh.
public actor FairPlayLock {
    public let policy: LockPolicy

    private static let staleAfter: Duration = .seconds(300)
    private static let listLimit = 50

    private struct Entry: Hashable, Comparable {
        var id: String
        /// Every position the game stands on: the list's and the board's. Empty means unreadable.
        var keys: [PositionKey]
        var isRealTime: Bool
        static func < (a: Entry, b: Entry) -> Bool { a.id < b.id }
    }

    private enum Standing: Hashable {
        case none
        case signedOut
        case unknown(String)
        case known(entries: [Entry], truncated: Bool)
    }

    private let epoch: LockEpoch
    private var knowledge: Knowledge?
    private var learnedAt: ContinuousClock.Instant?
    /// Positions from the game stream, and apart from them a placed move's. They stand beside the list position, never in place of it,
    /// and stay until the caller clears them, so a stale one can only close more, never open.
    private var board: [String: Position] = [:]
    private var placed: [String: Position] = [:]
    private var tried: [String: [Position]] = [:]
    private var standing: Standing = .none
    private var standingGames: [PositionKey: StandingGame] = [:]
    private var continuations: [Int: AsyncStream<LockChange>.Continuation] = [:]
    private var nextListener = 0

    public init(policy: LockPolicy = .position) {
        self.init(policy: policy, now: { .now })
    }

    /// For tests that move time by hand. Every permit this lock issues reads the same clock.
    package init(policy: LockPolicy, now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.policy = policy
        epoch = LockEpoch(now: now)
    }

    deinit {
        for continuation in continuations.values { continuation.finish() }
    }

    /// An update older than the one held is ignored, except sign out, which always applies.
    public func update(_ knowledge: Knowledge, at learnedAt: ContinuousClock.Instant) {
        if case .signedOut = knowledge {
            board = [:]
            placed = [:]
            tried = [:]
        } else if let held = self.learnedAt, learnedAt < held {
            return
        }
        self.knowledge = knowledge
        self.learnedAt = max(learnedAt, self.learnedAt ?? learnedAt)
        refresh()
    }

    /// A game the list does not hold yet stands as a real-time game until the list is read again.
    public func setBoardPosition(gameID: String, position: Position) {
        board[gameID] = position
        refresh()
    }

    public func clearBoardPosition(gameID: String) {
        board[gameID] = nil
        refresh()
    }

    /// The position a placed move would make. It stands beside the game's listed and board positions, and for a
    /// game the lock does not know it stands as a real-time game, which closes everything.
    public func setPlacedPosition(gameID: String, position: Position) {
        placed[gameID] = position
        refresh()
    }

    public func clearPlacedPosition(gameID: String) {
        placed[gameID] = nil
        refresh()
    }

    /// Every position of a line the player is trying on the board. Each stands exactly as a placed position does,
    /// and they stay until the caller clears them, whether or not the game is open.
    public func setTriedPositions(gameID: String, positions: [Position]) {
        if case .signedOut = knowledge { return }
        tried[gameID] = positions.isEmpty ? nil : positions
        refresh()
    }

    public func clearTriedPositions(gameID: String) {
        tried[gameID] = nil
        refresh()
    }

    /// Under `.lichess` the refusal covers the position and the positions of `record`, so the caller passes the
    /// game's whole record.
    public func evaluationPermit(
        for position: Position, in record: GameRecord, at now: ContinuousClock.Instant
    ) -> Result<EvaluationPermit, Refusal> {
        if case .signedOut = knowledge { return .failure(.unknown("signed out")) }
        if let refusal = gate(at: now) { return .failure(refusal) }
        let permit = EvaluationPermit(position: position, epoch: epoch, deadline: deadline)
        let games = resolvedGames()
        if games.isEmpty { return .success(permit) }
        if games.contains(where: \.isRealTime) { return .failure(.realTimeInProgress) }
        switch policy {
        case .absolute:
            return .failure(.gameInProgress)
        case .position:
            if touchesStanding(record: record, extra: position) { return .failure(.standingPosition) }
        case .lichess:
            let current = Set(games.flatMap(\.keys))
            if touches(current, record: record, extra: position) { return .failure(.gameInProgress) }
        }
        return .success(permit)
    }

    public func viewingPermit(
        for record: GameRecord, at now: ContinuousClock.Instant
    ) -> Result<ViewingPermit, Refusal> {
        if case .signedOut = knowledge {
            return .success(ViewingPermit(record: record, epoch: epoch, deadline: nil))
        }
        if let refusal = gate(at: now) { return .failure(refusal) }
        let permit = ViewingPermit(record: record, epoch: epoch, deadline: deadline)
        let games = resolvedGames()
        if games.isEmpty { return .success(permit) }
        if games.contains(where: \.isRealTime) { return .failure(.realTimeInProgress) }
        switch policy {
        case .absolute:
            return .failure(.gameInProgress)
        case .position:
            if touchesStanding(record: record, extra: nil) { return .failure(.standingPosition) }
        case .lichess:
            break
        }
        return .success(permit)
    }

    /// Signed out, or a fresh, whole list with no real-time game in progress. Under `.absolute` any game in
    /// progress closes it. Under the other policies a correspondence game does not: an engine that answers moves
    /// can be fed any game's moves, so the practice game checks each position with `allows` before the engine
    /// moves, and a position within reach of a game in progress ends the engine.
    public func practicePermit(at now: ContinuousClock.Instant) -> Result<PracticePermit, Refusal> {
        let check: @Sendable (Position) async -> Bool = { [weak self] position in
            await self?.practiceAllows(position) ?? false
        }
        if case .signedOut = knowledge { return .success(PracticePermit(epoch: epoch, deadline: nil, check: check)) }
        if let refusal = gate(at: now) { return .failure(refusal) }
        let games = resolvedGames()
        if games.contains(where: \.isRealTime) { return .failure(.realTimeInProgress) }
        if policy == .absolute, !games.isEmpty { return .failure(.gameInProgress) }
        return .success(PracticePermit(epoch: epoch, deadline: deadline, check: check))
    }

    /// Whether the engine may answer in this position.
    public func practiceAllows(_ position: Position) -> Bool {
        if case .signedOut = knowledge { return true }
        let games = resolvedGames()
        if games.contains(where: \.isRealTime) { return false }
        switch policy {
        case .absolute:
            return games.isEmpty
        case .position:
            return !touchesStanding(record: nil, extra: position)
        case .lichess:
            return !games.flatMap(\.keys).contains(position.key)
        }
    }

    public func changes() -> AsyncStream<LockChange> {
        let id = nextListener
        nextListener += 1
        let (stream, continuation) = AsyncStream.makeStream(of: LockChange.self, bufferingPolicy: .bufferingNewest(1))
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.drop(id) }
        }
        return stream
    }

    public var listenerCount: Int { continuations.count }

    private func drop(_ id: Int) {
        continuations[id] = nil
    }

    private var deadline: ContinuousClock.Instant? {
        learnedAt.map { $0 + Self.staleAfter }
    }

    private func resolvedGames() -> [Entry] {
        guard case .known(let entries, _) = standing else { return [] }
        return entries
    }

    /// Nil when the lock may go on to the policy. Signed out passes here and each permit decides.
    private func gate(at now: ContinuousClock.Instant) -> Refusal? {
        guard let knowledge, let learnedAt else { return .unknown("no list read yet") }
        switch knowledge {
        case .signedOut:
            return nil
        case .unknown(let reason):
            return .unknown(reason)
        case .known(let games, let truncated):
            if learnedAt > now || now - learnedAt > Self.staleAfter { return .stale }
            if truncated || games.count >= Self.listLimit { return .truncatedList }
            if resolvedGames().contains(where: { $0.keys.isEmpty }) { return .unreadablePosition }
            return nil
        }
    }

    private func touches(_ keys: Set<PositionKey>, record: GameRecord, extra: Position?) -> Bool {
        if let extra, keys.contains(extra.key) { return true }
        return record.positions.contains { keys.contains($0.key) }
    }

    private func touchesStanding(record: GameRecord?, extra: Position?) -> Bool {
        let games = Array(standingGames.values)
        func standing(_ position: Position) -> Bool {
            let key = position.key
            let placement = Placement(position)
            return games.contains { $0.reaches(position, key: key, placement: placement) }
        }
        if let extra, standing(extra) { return true }
        return record?.positions.contains(where: standing) ?? false
    }

    private func refresh() {
        var next: Standing
        var positions: [Position] = []
        switch knowledge {
        case nil:
            next = .none
        case .signedOut:
            next = .signedOut
        case .unknown(let reason):
            next = .unknown(reason)
        case .known(let games, let truncated):
            var entries: [Entry] = []
            var listed = Set<String>()
            for game in games {
                listed.insert(game.id)
                let held = [game.position, board[game.id], placed[game.id]].compactMap { $0 } + (tried[game.id] ?? [])
                positions += held
                entries.append(Entry(id: game.id, keys: held.map(\.key), isRealTime: game.isRealTime))
            }
            for id in Set(board.keys).union(placed.keys).union(tried.keys).sorted() where !listed.contains(id) {
                let held = [board[id], placed[id]].compactMap { $0 } + (tried[id] ?? [])
                positions += held
                entries.append(Entry(id: id, keys: held.map(\.key), isRealTime: true))
            }
            next = .known(entries: entries.sorted(), truncated: truncated)
        }
        if policy == .position, !positions.isEmpty {
            standingGames = StandingGame.build(positions, reusing: standingGames)
        } else {
            standingGames = [:]
        }
        guard next != standing else { return }
        standing = next
        epoch.advance()
        for continuation in continuations.values { continuation.yield(.standingSetChanged) }
    }
}
