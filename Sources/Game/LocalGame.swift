import Foundation
import Rules

/// Both sides played on this Mac with no network, through the same send states.
///
/// `.correspondence` places a move and waits for `send`. `.realTime` and `.local` send on release.
/// Either side may move, and the player's own resignation is the one `resign` records.
public actor LocalGame: GameSource {
    public nonisolated let snapshots: AsyncStream<GameSnapshot>
    private let continuation: AsyncStream<GameSnapshot>.Continuation

    private let id = "local-" + UUID().uuidString.prefix(8).lowercased()
    private let kind: GameKind
    private let playerSide: Side
    private var line: Line
    private var pending: Move?
    private var sendState: SendState = .none
    private var result: GameResult?
    private var drawOfferedBy: Side?
    private var closed = false

    public init(start: Position = .start, playerSide: Side = .white) {
        self.init(start: start, playerSide: playerSide, kind: .local)
    }

    public init(start: Position, playerSide: Side, kind: GameKind) {
        self.kind = kind
        self.playerSide = playerSide
        line = Line(start: start)
        (snapshots, continuation) = AsyncStream.makeStream(of: GameSnapshot.self)
        continuation.yield(Self.makeSnapshot(
            id: id, kind: kind, line: line, playerSide: playerSide, pending: nil, sendState: .none,
            result: nil, drawOfferedBy: nil
        ))
    }

    public func place(_ move: Move) async throws {
        try guardOpen()
        guard sendState != .sending else { throw GameError.busy }
        guard let legal = UCI.normalize(move.uci, in: line.current) else { throw GameError.illegalMove }
        pending = legal
        sendState = .placed
        if kind == .correspondence {
            publish()
        } else {
            transmit()
        }
    }

    public func send() async throws {
        try guardOpen()
        guard sendState != .sending else { throw GameError.busy }
        guard sendState == .placed else { throw GameError.nothingPlaced }
        transmit()
    }

    public func takeBack() async {
        guard sendState == .placed else { return }
        pending = nil
        sendState = .none
        publish()
    }

    public func askTakeback() async throws {
        try guardOpen()
        guard sendState != .sending else { throw GameError.busy }
        if sendState == .placed {
            await takeBack()
            return
        }
        guard !line.moves.isEmpty else { throw GameError.nothingPlaced }
        line.dropLast()
        drawOfferedBy = nil
        sendState = .none
        publish()
    }

    /// Sets a move down only while `side` is to move, for a game in which each side has its own hand.
    public func place(_ move: Move, for side: Side) async throws {
        guard line.current.sideToMove == side else { throw GameError.notAvailable }
        try await place(move)
    }

    /// Takes back `plies` moves at once, for a game whose other side answers by itself.
    public func takeBack(plies: Int) async throws {
        try guardOpen()
        guard sendState != .sending else { throw GameError.busy }
        guard plies >= 1, line.moves.count >= plies else { throw GameError.nothingPlaced }
        for _ in 0..<plies { line.dropLast() }
        pending = nil
        drawOfferedBy = nil
        sendState = .none
        publish()
    }

    public func premove(_ move: Move?) async {}

    public func offerDraw() async throws {
        try guardOpen()
        drawOfferedBy = line.current.sideToMove
        publish()
    }

    public func answerOffer(_ offer: OfferKind, accept: Bool) async throws {
        try guardOpen()
        guard offer == .draw, drawOfferedBy != nil else { throw GameError.nothingPlaced }
        drawOfferedBy = nil
        if accept { result = GameResult(outcome: .draw, reason: .agreement) }
        publish()
    }

    public func resign() async throws {
        try await resign(side: playerSide)
    }

    /// In a game two people play on one device, the side to move is the one resigning.
    public func resign(side: Side) async throws {
        try guardOpen()
        pending = nil
        sendState = .none
        result = GameResult(outcome: .win(side.opposite), reason: .resignation)
        publish()
    }

    public func abort() async throws {
        try guardOpen()
        guard line.moves.count < 2 else { throw GameError.notAvailable }
        pending = nil
        sendState = .none
        result = GameResult(outcome: .aborted, reason: .aborted)
        publish()
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        pending = nil
        sendState = .none
        continuation.finish()
    }

    private func guardOpen() throws {
        if closed { throw GameError.notAvailable }
        if result != nil { throw GameError.gameOver }
    }

    private func transmit() {
        guard let move = pending else { return }
        sendState = .sending
        publish()
        pending = nil
        line.append(move)
        drawOfferedBy = nil
        let position = line.current
        if position.isCheckmate {
            result = GameResult(outcome: .win(position.sideToMove.opposite), reason: .checkmate)
        } else if position.isStalemate {
            result = GameResult(outcome: .draw, reason: .stalemate)
        } else if let reason = Endings.automaticDraw(line) {
            result = GameResult(outcome: .draw, reason: reason)
        }
        sendState = result == nil ? .sent : .none
        publish()
    }

    private func publish() {
        guard !closed else { return }
        continuation.yield(snapshot())
    }

    private func snapshot() -> GameSnapshot {
        Self.makeSnapshot(
            id: id, kind: kind, line: line, playerSide: playerSide, pending: pending, sendState: sendState,
            result: result, drawOfferedBy: drawOfferedBy
        )
    }

    private static func makeSnapshot(
        id: String, kind: GameKind, line: Line, playerSide: Side, pending: Move?, sendState: SendState,
        result: GameResult?, drawOfferedBy: Side?
    ) -> GameSnapshot {
        var shown = line
        if let pending { shown.append(pending) }
        let waiting = sendState == .placed || sendState == .sending
        return GameSnapshot(
            id: id, kind: kind, positions: shown.positions, moves: shown.moves, playerSide: playerSide,
            players: [.white: PlayerInfo(name: "White"), .black: PlayerInfo(name: "Black")],
            lastMove: shown.moves.last, result: result,
            offers: PendingOffers(drawOfferedBy: drawOfferedBy),
            sendState: sendState, placedMove: waiting ? pending : nil,
            isAbortable: result == nil && line.moves.count < 2
        )
    }
}
