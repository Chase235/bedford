import FairPlay
import Lichess
import Rules

/// A game on Lichess, driven by the game stream and the wire.
public actor LichessGame: GameSource {
    public nonisolated let snapshots: AsyncStream<GameSnapshot>
    private let continuation: AsyncStream<GameSnapshot>.Continuation
    /// The chat and opponent-gone lines of the game stream, as they arrive. They change no snapshot.
    public nonisolated let words: AsyncStream<GameStreamEvent>
    private let wordsContinuation: AsyncStream<GameStreamEvent>.Continuation

    private let gameID: String
    private let wire: any GameWire
    private let lock: FairPlayLock
    private let playerSide: Side
    private let now: @Sendable () -> ContinuousClock.Instant

    private var streamTask: Task<Void, Never>?
    private var generation = 0
    private var closed = false

    private var full: GameFull?
    private var kind: GameKind = .realTime
    private var start: Position = .start
    private var server = Line(start: .start)
    private var state: GameState?
    private var result: GameResult?
    private var whiteClock: ClockReading?
    private var blackClock: ClockReading?
    private var listClock: (seconds: Int, readAt: ContinuousClock.Instant, ply: Int?)?

    private var pending: Move?
    private var sendState: SendState = .none
    private var unanswered = false
    private var held: Move?
    private var notice: String?

    /// Why the game cannot be played here, once it is known. The snapshots have finished.
    public private(set) var unplayableReason: String?


    public init(
        gameID: String, wire: any GameWire, lock: FairPlayLock, playerSide: Side,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.gameID = gameID
        self.wire = wire
        self.lock = lock
        self.playerSide = playerSide
        self.now = now
        (snapshots, continuation) = AsyncStream.makeStream(of: GameSnapshot.self)
        (words, wordsContinuation) = AsyncStream.makeStream(of: GameStreamEvent.self)
        continuation.onTermination = { [weak self] reason in
            guard case .cancelled = reason else { return }
            Task { await self?.close() }
        }
        Task { await self.open() }
    }

    /// Kept for the contract only. It holds a lock of its own that nothing else reads and assumes White.
    @available(*, unavailable, message: "Use init(gameID:wire:lock:playerSide:), which shares the app's lock.")
    public init(gameID: String, client: LichessClient) {
        self.init(gameID: gameID, wire: client, lock: FairPlayLock(), playerSide: .white)
    }

    /// The list's seconds left for the player in a correspondence game, and when the list was read.
    public func supplySecondsLeft(_ seconds: Int, readAt: ContinuousClock.Instant) {
        listClock = (seconds, readAt, state == nil ? nil : server.moves.count)
    }

    public func place(_ move: Move) async throws {
        try guardOpen()
        guard sendState != .sending else { throw GameError.busy }
        guard server.current.sideToMove == playerSide else { throw GameError.notYourTurn }
        guard let legal = UCI.normalize(move.uci, in: server.current) else { throw GameError.illegalMove }
        pending = legal
        sendState = .placed
        if kind == .realTime {
            await transmit()
        } else {
            await publish()
        }
    }

    public func send() async throws {
        try guardOpen()
        if sendState == .sending { throw GameError.busy }
        guard sendState == .placed, pending != nil else { throw GameError.nothingPlaced }
        await transmit()
    }

    public func takeBack() async {
        guard sendState == .placed else { return }
        pending = nil
        sendState = .none
        await publish()
    }

    public func askTakeback() async throws {
        try guardOpen()
        try await wire.takeback(gameID: gameID, accept: true)
    }

    public func premove(_ move: Move?) async {
        guard kind == .realTime, result == nil, !closed, state != nil else { return }
        guard let move else {
            held = nil
            await publish()
            return
        }
        let ahead = ownLine
        let mine = ahead.current.sideToMove != playerSide || pending != nil
        guard mine, ahead.current.piece(at: move.from)?.side == playerSide, move.from != move.to else { return }
        held = move
        await publish()
    }

    public func offerDraw() async throws {
        try guardOpen()
        try await wire.draw(gameID: gameID, accept: true)
    }

    public func answerOffer(_ offer: OfferKind, accept: Bool) async throws {
        try guardOpen()
        let pending = state.map { offer == .draw ? $0.wdraw == true || $0.bdraw == true : $0.wtakeback == true || $0.btakeback == true }
        guard pending == true else { throw GameError.nothingPlaced }
        switch offer {
        case .draw: try await wire.draw(gameID: gameID, accept: accept)
        case .takeback: try await wire.takeback(gameID: gameID, accept: accept)
        }
    }

    public func resign() async throws {
        try guardOpen()
        try await wire.resign(gameID: gameID)
    }

    public func abort() async throws {
        try guardOpen()
        try await wire.abort(gameID: gameID)
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        generation += 1
        streamTask?.cancel()
        pending = nil
        held = nil
        sendState = .none
        continuation.finish()
        wordsContinuation.finish()
        await lock.clearBoardPosition(gameID: gameID)
        await lock.clearPlacedPosition(gameID: gameID)
    }

    private func guardOpen() throws {
        if closed || unplayableReason != nil || state == nil { throw GameError.notAvailable }
        if result != nil { throw GameError.gameOver }
    }

    private var ownLine: Line {
        var line = server
        if let pending { line.append(pending) }
        return line
    }

    private func open() {
        guard !closed, streamTask == nil else { return }
        startStream()
    }

    private func startStream() {
        generation += 1
        let mine = generation
        streamTask?.cancel()
        streamTask = Task { await self.read(mine) }
    }

    private func read(_ mine: Int) async {
        let stream = await wire.gameStream(id: gameID)
        do {
            for try await event in stream {
                guard mine == generation, !closed else { return }
                await handle(event)
            }
            guard mine == generation, !closed else { return }
            if result == nil { await end("The connection to this game was lost.") }
        } catch {
            guard mine == generation, !closed else { return }
            await end(Self.reason(for: error))
        }
    }

    private static func reason(for error: Error) -> String {
        switch error as? LichessError {
        case .http(let status, _)?:
            switch status {
            case 401: return "You are signed out. Sign in again."
            case 404: return "Lichess has no such game. Press Cmd-R to read the list again."
            default: return "Bedford cannot play this game. Open it on lichess.org."
            }
        case .unauthorized?, .notSignedIn?: return "You are signed out. Sign in again."
        case .decoding?: return "Bedford could not read what Lichess sent."
        default: return "The connection to this game was lost."
        }
    }

    private func end(_ reason: String) async {
        guard unplayableReason == nil else { return }
        unplayableReason = reason
        generation += 1
        streamTask?.cancel()
        notice = reason
        if let last = snapshot() { continuation.yield(last) }
        notice = nil
        continuation.finish()
        wordsContinuation.finish()
    }

    private func handle(_ event: GameStreamEvent) async {
        switch event {
        case .gameFull(let game):
            guard game.variant.key == "standard" else {
                await end("Bedford plays standard chess only. Open this game on lichess.org.")
                return
            }
            let fen = game.initialFen
            guard let begin = fen == "startpos" ? Position.start : Position(fen: fen) else {
                await end("Bedford cannot read where this game began.")
                return
            }
            full = game
            kind = game.clock == nil ? .correspondence : .realTime
            start = begin
            await apply(game.state, isFull: true)
        case .gameState(let next):
            guard full != nil else { return }
            await apply(next, isFull: false)
        case .chatLine, .opponentGone:
            wordsContinuation.yield(event)
        default:
            break
        }
    }

    private func apply(_ next: GameState, isFull: Bool) async {
        guard let line = Line.replay(start: start, uci: next.moves) else {
            await end("Bedford could not read this game's moves.")
            return
        }
        let before = server.moves
        server = line
        state = next
        let learned = now()
        whiteClock = reading(next.wtime, at: learned)
        blackClock = reading(next.btime, at: learned)
        result = Endings.result(status: next.status, winner: next.winner, line: line)
        if let list = listClock, list.ply == nil {
            listClock = list.readAt >= learned ? (list.seconds, list.readAt, line.moves.count) : nil
        }
        notice = nil
        let changed = line.moves != before
        let extended = line.moves.starts(with: before)

        switch sendState {
        case .placed:
            if changed || result != nil { dropPending("The game changed, so your placed move was taken back.") }
        case .sending:
            reconcileSending(before: before, isFull: isFull)
        case .sent, .refused:
            if changed || result != nil { sendState = .none }
        case .none:
            break
        }
        if result != nil || !extended { held = nil }
        if let premove = held, result == nil, pending == nil, server.current.sideToMove == playerSide,
           UCI.normalize(premove.uci, in: server.current) == nil {
            held = nil
        }
        await publish()
        await playHeldPremove()
    }

    private func reconcileSending(before: [Move], isFull: Bool) {
        guard let move = pending else { return }
        let expected = before + [move]
        if server.moves.starts(with: expected) {
            pending = nil
            unanswered = false
            sendState = server.moves.count == expected.count && result == nil ? .sent : .none
        } else if server.moves == before && result == nil {
            guard unanswered, isFull else { return }
            pending = nil
            unanswered = false
            sendState = .refused(reason: "That move did not reach Lichess.")
        } else {
            dropPending("The game changed, so your move was not sent.")
        }
    }

    private func dropPending(_ words: String) {
        pending = nil
        unanswered = false
        sendState = .none
        notice = words
    }

    private func playHeldPremove() async {
        guard let premove = held, kind == .realTime, result == nil, pending == nil, sendState != .sending,
              server.current.sideToMove == playerSide
        else { return }
        held = nil
        guard let legal = UCI.normalize(premove.uci, in: server.current) else {
            await publish()
            return
        }
        pending = legal
        sendState = .placed
        await transmit()
    }

    private func transmit() async {
        guard let move = pending else { return }
        sendState = .sending
        unanswered = false
        await publish()
        guard !closed, sendState == .sending, pending == move else { return }
        do {
            try await wire.playMove(gameID: gameID, uci: move.uci)
        } catch {
            await failed(error, move)
        }
    }

    private func failed(_ error: Error, _ move: Move) async {
        guard sendState == .sending, pending == move, !closed else { return }
        let words: String
        switch error as? LichessError {
        case .http(let status, let message)? where status < 500:
            words = message ?? "Lichess refused that move."
        case .rateLimited?:
            words = "Lichess asked Bedford to wait. Try again soon."
        case .unauthorized?, .notSignedIn?:
            words = "You are signed out. Sign in again."
        default:
            unanswered = true
            startStream()
            return
        }
        pending = nil
        sendState = .refused(reason: words)
        await publish()
    }

    private func reading(_ milliseconds: Int, at learned: ContinuousClock.Instant) -> ClockReading? {
        if kind == .correspondence, milliseconds >= Int(Int32.max) { return nil }
        return ClockReading(remaining: .milliseconds(milliseconds), learnedAt: learned)
    }

    private func publish() async {
        guard !closed, state != nil else { return }
        await tellLock()
        guard !closed, let snapshot = snapshot() else { return }
        notice = nil
        continuation.yield(snapshot)
    }

    /// Lets a test hold the game inside the lock call, where actor reentrancy opens.
    var lockPause: (@Sendable () async -> Void)?

    func setLockPause(_ pause: (@Sendable () async -> Void)?) {
        lockPause = pause
    }

    private func tellLock() async {
        await lockPause?()
        if result != nil {
            await lock.clearBoardPosition(gameID: gameID)
            await lock.clearPlacedPosition(gameID: gameID)
            return
        }
        await lock.setBoardPosition(gameID: gameID, position: server.current)
        if pending != nil {
            await lock.setPlacedPosition(gameID: gameID, position: ownLine.current)
        } else {
            await lock.clearPlacedPosition(gameID: gameID)
        }
    }

    private func snapshot() -> GameSnapshot? {
        guard let full, let state else { return nil }
        let line = ownLine
        let waiting = sendState == .placed || sendState == .sending
        var white = whiteClock, black = blackClock
        if kind == .correspondence, let list = listClock, list.ply == server.moves.count,
           server.current.sideToMove == playerSide {
            let own = ClockReading(remaining: .seconds(list.seconds), learnedAt: list.readAt)
            if playerSide == .white { white = own } else { black = own }
        }
        return GameSnapshot(
            id: gameID, kind: kind, positions: line.positions, moves: line.moves, playerSide: playerSide,
            players: [.white: Self.info(full.white), .black: Self.info(full.black)],
            timeControl: Self.timeControl(of: full), whiteClock: white, blackClock: black, lastMove: line.moves.last, result: result,
            offers: PendingOffers(
                drawOfferedBy: state.wdraw == true ? .white : state.bdraw == true ? .black : nil,
                takebackProposedBy: state.wtakeback == true ? .white : state.btakeback == true ? .black : nil
            ),
            sendState: sendState, placedMove: waiting ? pending : nil, premove: held,
            isAbortable: result == nil && server.moves.count < 2, notice: notice
        )
    }

    private static func timeControl(of game: GameFull) -> TimeControl {
        if let clock = game.clock {
            return .realTime(initial: .milliseconds(clock.initial), increment: .milliseconds(clock.increment))
        }
        return game.daysPerTurn.map { .correspondence(daysPerMove: $0) } ?? .none
    }

    private static func info(_ player: GamePlayer) -> PlayerInfo {
        let name = player.name ?? player.aiLevel.map { "Lichess AI level \($0)" } ?? "Anonymous"
        return PlayerInfo(name: name, rating: player.rating, title: player.title)
    }
}
