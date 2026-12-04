import FairPlay
import Rules

/// What plays the machine's side. It holds the practice permit it was built with, and only the lock makes one.
public protocol PracticeOpponent: Sendable {
    var permit: PracticePermit { get }
    /// How the machine is named beside the board: its program and its level.
    var name: String { get }
    /// A move for the side to move after `moves`, or nil when it has ended or cannot answer.
    func reply(start: Position, moves: [Move]) async -> Move?
    /// Ends whatever runs behind it. Later replies are nil.
    func end() async
}

public enum PracticeEnd: Sendable, Hashable {
    case permitEnded
    case opponentFailed
    /// The game reached a position within two plies of a game in progress.
    case standingPosition
}

/// What the game does once its opponent has ended: go on with a new one under a new permit, or go on as two
/// players with a line that says why.
public enum PracticeNext: Sendable {
    case goOn(any PracticeOpponent)
    case twoPlayers(String)
}

/// Answers at once with a legal move, for the demo and the tests. It is no engine and runs nothing.
public struct InstantOpponent: PracticeOpponent {
    public let permit: PracticePermit
    public let name: String
    private let recorded: [String]

    /// `recorded` holds its replies in SAN, one for each of its turns. Past them, or when one is not legal, it
    /// plays the first legal move in board order.
    public init(permit: PracticePermit, name: String, recorded: [String] = []) {
        self.permit = permit
        self.name = name
        self.recorded = recorded
    }

    public func reply(start: Position, moves: [Move]) async -> Move? {
        guard permit.isValid else { return nil }
        var position = start
        for move in moves {
            guard let next = position.applying(move) else { return nil }
            position = next
        }
        let turn = moves.count / 2
        if turn < recorded.count, let move = position.move(san: recorded[turn]) { return move }
        return position.legalMoves().min { $0.uci < $1.uci }
    }

    public func end() async {}
}

/// A game on this Mac in which a machine plays one side for as long as its practice permit stands.
///
/// When the permit ends the opponent is ended first and `next` is asked second. Without a new opponent the same
/// game goes on as two players on this Mac.
public actor PracticeGame: GameSource {
    public nonisolated let snapshots: AsyncStream<GameSnapshot>
    private let continuation: AsyncStream<GameSnapshot>.Continuation

    public static let endedWords = "The engine was ended. This game goes on as two players on this Mac."
    static let drawWords = "The machine takes no draw offers. Play on, or resign."

    private let inner: LocalGame
    private let playerSide: Side
    private let playerName: String
    private let machineName: String
    private let next: @Sendable (PracticeEnd) async -> PracticeNext
    private var opponent: (any PracticeOpponent)?
    private var twoPlayers = false
    private var notice: String?
    private var last: GameSnapshot?
    private var token = 0
    private var asked: (token: Int, ply: Int)?
    private var watcher: Task<Void, Never>?
    private var closed = false

    public init(
        opponent: any PracticeOpponent, start: Position = .start, playerSide: Side, playerName: String = "You",
        next: @escaping @Sendable (PracticeEnd) async -> PracticeNext = { _ in .twoPlayers(PracticeGame.endedWords) }
    ) {
        self.playerSide = playerSide
        self.playerName = playerName
        self.next = next
        self.opponent = opponent
        machineName = opponent.name
        let inner = LocalGame(start: start, playerSide: playerSide, kind: .realTime)
        self.inner = inner
        (snapshots, continuation) = AsyncStream.makeStream(of: GameSnapshot.self)
        Task { [weak self] in
            await self?.watch(opponent)
            for await snapshot in inner.snapshots { await self?.receive(snapshot) }
        }
    }

    /// True while a machine holds the other side.
    public var hasOpponent: Bool { opponent != nil }

    public func place(_ move: Move) async throws {
        if twoPlayers {
            try await inner.place(move)
        } else {
            try await inner.place(move, for: playerSide)
        }
    }

    public func send() async throws { try await inner.send() }

    public func takeBack() async { await inner.takeBack() }

    /// With the machine playing, the player's last move comes back, and the machine's answer to it with it.
    public func askTakeback() async throws {
        guard !twoPlayers, let snapshot = last else { return try await inner.askTakeback() }
        token += 1
        try await inner.takeBack(plies: snapshot.current.sideToMove == playerSide ? 2 : 1)
    }

    public func premove(_ move: Move?) async {}

    public func offerDraw() async throws {
        guard twoPlayers else {
            notice = Self.drawWords
            publish()
            return
        }
        try await inner.offerDraw()
    }

    public func answerOffer(_ offer: OfferKind, accept: Bool) async throws {
        try await inner.answerOffer(offer, accept: accept)
    }

    public func resign() async throws { try await inner.resign() }

    public func abort() async throws { try await inner.abort() }

    public func close() async {
        guard !closed else { return }
        closed = true
        await dismiss()
        await inner.close()
        continuation.finish()
    }

    private func dismiss() async {
        token += 1
        watcher?.cancel()
        watcher = nil
        let old = opponent
        opponent = nil
        await old?.end()
    }

    private func watch(_ opponent: any PracticeOpponent) {
        watcher?.cancel()
        let permit = opponent.permit
        watcher = Task { [weak self] in
            await permit.untilEnded()
            guard !Task.isCancelled else { return }
            await self?.stopped(.permitEnded)
        }
    }

    private func stopped(_ end: PracticeEnd) async {
        guard let held = opponent, !closed else { return }
        if end == .permitEnded, held.permit.isValid { return }
        await dismiss()
        guard !closed, last?.result == nil else { return }
        switch await next(end) {
        case .goOn(let new):
            guard !closed, !twoPlayers else { return await new.end() }
            opponent = new
            watch(new)
            think()
        case .twoPlayers(let words):
            guard !closed else { return }
            twoPlayers = true
            notice = words
            publish()
        }
    }

    private func receive(_ raw: GameSnapshot) async {
        guard !closed else { return }
        // The machine's move is shown when it lands, never as a move being sent.
        if !twoPlayers, raw.sendState == .sending, raw.positions.count >= 2,
           raw.positions[raw.positions.count - 2].sideToMove != playerSide { return }
        last = raw
        notice = nil
        publish()
        if raw.result != nil { await dismiss() } else { think() }
    }

    private func think() {
        guard let opponent, !twoPlayers, !closed, let snapshot = last, snapshot.result == nil,
              snapshot.placedMove == nil, snapshot.current.sideToMove != playerSide
        else { return }
        // The permit's own wait ends the opponent. This catches a permit that ended before anyone was woken.
        guard opponent.permit.isValid else {
            Task { [weak self] in await self?.stopped(.permitEnded) }
            return
        }
        let ply = snapshot.moves.count
        if let asked, asked.token == token, asked.ply == ply { return }
        asked = (token, ply)
        let mine = token, start = snapshot.positions[0], moves = snapshot.moves, current = snapshot.current
        Task { [weak self] in
            guard await opponent.permit.allows(current) else {
                await self?.stopped(.standingPosition)
                return
            }
            let move = await opponent.reply(start: start, moves: moves)
            await self?.answered(move, token: mine, by: opponent)
        }
    }

    private func answered(_ move: Move?, token mine: Int, by opponent: any PracticeOpponent) async {
        guard mine == token, !closed, !twoPlayers else { return }
        // A reply that lands after its permit ended is dropped.
        guard opponent.permit.isValid else { return await stopped(.permitEnded) }
        guard let move, (try? await inner.place(move, for: playerSide.opposite)) != nil else {
            return await stopped(.opponentFailed)
        }
    }

    private func publish() {
        guard !closed, let raw = last else { return }
        var shown = raw
        shown.notice = notice
        if twoPlayers {
            shown.kind = .local
        } else {
            shown.kind = .realTime
            shown.players = [
                playerSide: PlayerInfo(name: playerName), playerSide.opposite: PlayerInfo(name: machineName),
            ]
            if shown.sendState == .sent, shown.current.sideToMove == playerSide { shown.sendState = .none }
        }
        continuation.yield(shown)
    }
}
