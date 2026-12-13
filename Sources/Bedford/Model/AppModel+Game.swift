import Board
import Design
import Foundation
import Game
import Lichess
import Rules
import Telemetry

struct OpenGame {
    var id: String
    var source: any GameSource
    var task: Task<Void, Never>
    var isLocal: Bool
}

public enum StepDirection: Sendable, Hashable {
    case back, forward, start, end
}

extension AppModel {
    // Opening and closing

    /// Opens a game in progress from the rail. One game is open at a time, and the one before it is closed first.
    @discardableResult
    public func openGame(id: String) async -> Bool {
        guard let row = list.row(id), row.kind == .game else { return false }
        guard row.isPlayable else {
            notice = "Bedford cannot play this game. Open it on lichess.org."
            return false
        }
        if open?.id == id, !(open?.isLocal ?? false) {
            surface = .game(id)
            return true
        }
        if asksBeforeLeaving({ [self] in _ = await openGame(id: id) }) { return false }
        openGeneration += 1
        let mine = openGeneration
        let swap = await swapBoard()
        defer { swap.end() }
        let secondsLeft = list.games.first { $0.id == id }?.secondsLeft
        let source = await factory.live(
            id: id, side: row.side, secondsLeft: secondsLeft, readAt: listStatus.lastRead ?? clock.now()
        )
        guard mine == openGeneration else {
            await source.close()
            return false
        }
        follow(source, id: id, isLocal: false, side: row.side)
        surface = .game(id)
        return true
    }

    /// A game on this Mac, with both sides played here.
    @discardableResult
    public func openLocalGame(side: Side = .white, start: Position = .start) async -> Bool {
        if asksBeforeLeaving({ [self] in _ = await openLocalGame(side: side, start: start) }) { return true }
        openGeneration += 1
        let mine = openGeneration
        let swap = await swapBoard()
        defer { swap.end() }
        let source = await factory.local(start: start, side: side)
        guard mine == openGeneration else {
            await source.close()
            return false
        }
        localCount += 1
        let id = "local-\(localCount)"
        follow(source, id: id, isLocal: true, side: side)
        surface = .game(id)
        return true
    }

    func follow(_ source: any GameSource, id: String, isLocal: Bool, side: Side) {
        snapshot = nil
        lookBack = LookBack()
        typedText = ""
        flipped = false
        statusNote = nil
        reviewNotice = nil
        let task = Task { [weak self] in
            for await next in source.snapshots { self?.receive(next, from: id) }
            self?.sourceEnded(id)
        }
        open = OpenGame(id: id, source: source, task: task, isLocal: isLocal)
        play = nil
        followWords(source, id: id, isLocal: isLocal)
    }

    /// Closes the open game's source and forgets it. The surface goes back to the overview.
    public func closeGame() async {
        guard let held = open else { return }
        open = nil
        held.task.cancel()
        leaveAsk = false
        leaveAgain = nil
        endWords()
        snapshot = nil
        play = nil
        lookBack = LookBack()
        typedText = ""
        if held.isLocal { tried.lines[held.id] = nil }
        if case .game = surface { surface = .overview }
        await held.source.close()
    }

    var openGameID: String? { open?.id }

    func receive(_ next: GameSnapshot, from id: String) {
        guard open?.id == id else { return }
        let first = snapshot == nil
        let finishedBefore = snapshot?.result != nil
        snapshot = next
        statusNote = nil
        followTriedLine(next, first: first)
        lookBack.gameChanged(count: liveCount(next))
        if next.result != nil, next.placedMove == nil { typedText = "" }
        if first { flipped = false }
        rebuildPlay()
        if next.result != nil, !first, !finishedBefore {
            Telemetry.capture(.finished(next, bot: open?.source is PracticeGame))
        }
        if let result = next.result, !finishedBefore, open?.isLocal == false {
            Task { await self.gameEnded(id: id, result: result) }
        }
    }

    private func gameEnded(id: String, result: GameResult) async {
        let winner: PlayerColor? = {
            if case .win(let side) = result.outcome { return side == .white ? .white : .black }
            return nil
        }()
        let status: String
        switch result.outcome {
        case .aborted: status = "aborted"
        case .draw: status = result.reason == .stalemate ? "stalemate" : "draw"
        case .win:
            switch result.reason {
            case .checkmate: status = "mate"
            case .resignation: status = "resign"
            case .time: status = "outoftime"
            default: status = "ended"
            }
        }
        list.gameFinished(id: id, words: ResultText.line(status: status, winner: winner))
        await tellList()
    }

    /// A read of the list carries the player's seconds left in a correspondence game, and it is fresher than the
    /// stream's clock, so the open game's strip takes it on every read and not only when the game was opened.
    func applyListClock() {
        guard let open, !open.isLocal, var snap = snapshot, snap.kind == .correspondence, snap.result == nil,
            let game = list.games.first(where: { $0.id == open.id }), let seconds = game.secondsLeft,
            game.isMyTurn, snap.current.sideToMove == snap.playerSide
        else { return }
        let reading = ClockReading(remaining: .seconds(seconds), learnedAt: game.readAt)
        let held = snap.playerSide == .white ? snap.whiteClock : snap.blackClock
        guard held != reading else { return }
        if snap.playerSide == .white { snap.whiteClock = reading } else { snap.blackClock = reading }
        snapshot = snap
        rebuildPlay()
        if let live = open.source as? LichessGame {
            Task { await live.supplySecondsLeft(seconds, readAt: game.readAt) }
        }
    }

    func sourceEnded(_ id: String) {
        guard open?.id == id else { return }
        if snapshot?.result == nil, !(open?.isLocal ?? true) {
            list.markUnplayable(id)
        }
    }

    // The game as a value

    func rebuildPlay() {
        guard let open, let snap = snapshot else {
            play = nil
            return
        }
        let pending = snap.placedMove != nil && snap.positions.count >= 2
        let count = liveCount(snap)
        let viewing = viewPly.flatMap { $0 < count ? $0 : nil }
        let movedOn = viewing != nil && lookBack.hasMovedOn(count: count)
        let placed = viewing == nil ? snap.placedMove : nil
        let position: Position
        let lastMove: Move?
        if let viewing {
            position = snap.positions[viewing]
            lastMove = viewing > 0 ? snap.moves[viewing - 1] : nil
        } else if placed != nil, snap.positions.count >= 2 {
            position = snap.positions[snap.positions.count - 2]
            lastMove = snap.moves.dropLast().last
        } else {
            position = snap.current
            lastMove = snap.moves.last
        }
        let bottom = flipped ? snap.playerSide.opposite : snap.playerSide
        var board = BoardModel(
            position: position, orientation: bottom, lastMove: lastMove, placedMove: placed,
            checkSquare: Presenter.checkSquare(position),
            resultPlates: viewing == nil ? Presenter.resultPlates(snap.result, in: snap.current) : [],
            movableSide: movableSide(snap, viewing: viewing)
        )
        board.kind = snap.kind == .correspondence ? .correspondence : .realTime
        board.premove = viewing == nil ? snap.premove : nil
        board.viewingEarlier = viewing != nil
        board.isFinished = snap.result != nil && viewing == nil
        switch snap.sendState {
        case .sending: board.sendState = .sending
        case .refused: board.sendState = .refused
        case .none, .placed, .sent: board.sendState = .idle
        }

        let typed = typedState(snap, viewing: viewing)
        var status = Presenter.statusLine(
            snapshot: snap, typed: typed, viewing: viewing, reviewNotice: reviewNotice, movedOn: movedOn)
        if let note = statusNote, viewing == nil { status = note }
        let clocks = (white: snap.whiteClock, black: snap.blackClock)
        var state = PlayState(
            gameID: open.id, isLocal: open.isLocal, board: board,
            top: Presenter.strip(
                side: bottom.opposite, snapshot: snap, viewing: viewing, truncatedTo: viewing ?? (pending ? count : nil),
                basis: snap.timeControl.basis, clocks: clocks
            ),
            bottom: Presenter.strip(
                side: bottom, snapshot: snap, viewing: viewing, truncatedTo: viewing ?? (pending ? count : nil),
                basis: snap.timeControl.basis, clocks: clocks
            ),
            statusLine: status,
            actions: viewing == nil ? Presenter.actions(for: snap) + reviewActions(snap, isLocal: open.isLocal) : [],
            moves: Presenter.moveRows(
                start: snap.positions[0], moves: Array(snap.moves.prefix(count)), positions: Array(snap.positions.prefix(count + 1))
            ),
            ply: viewing ?? count, plyCount: count, isViewingEarlier: viewing != nil, typed: typed,
            result: snap.result, isAbortable: snap.isAbortable, kind: snap.kind,
            reviewNote: snap.result == nil || viewing != nil ? nil : reviewNotice
        )
        state.hasMovedOn = movedOn
        state.statusRests = snap.isQuiet && statusNote == nil && typed.isEmpty && viewing == nil
        showTriedLine(in: &state, snap: snap, viewing: viewing)
        play = state
        addWordsToPlay(snap, viewing: viewing)
    }

    private func reviewActions(_ snap: GameSnapshot, isLocal: Bool) -> [GameAction] {
        guard snap.result != nil, !isLocal else { return [] }
        return [GameAction(kind: .review, title: "Review", isEnabled: true, hold: nil)]
    }

    private func movableSide(_ snap: GameSnapshot, viewing: Int?) -> Side? {
        guard snap.result == nil, viewing == nil else { return nil }
        if snap.kind == .local { return snap.current.sideToMove }
        return snap.playerSide
    }

    private func typedState(_ snap: GameSnapshot, viewing: Int?) -> TypedMoveState {
        guard !typedText.isEmpty, viewing == nil, snap.result == nil, snap.sendState != .sending else { return .empty }
        if let tip = triedTypingPosition(snap) { return TypedMove.match(typedText, in: tip) }
        guard snap.sendState != .placed else { return .empty }
        let position = snap.current
        guard snap.kind == .local || position.sideToMove == snap.playerSide else { return .empty }
        return TypedMove.match(typedText, in: position)
    }

    // Moves

    public func legalDestinations(from square: Square) -> Set<Square> {
        if case .puzzle = surface { return puzzleDestinations(from: square) }
        guard let board = play?.board, !board.viewingEarlier else { return [] }
        return Set(triedPosition(holding: square, on: board).legalMoves(from: square).map(\.to))
    }

    public func requiresPromotion(from: Square, to: Square) -> Bool {
        guard let position = play?.board.position else { return false }
        return position.legalMoves(from: from).contains { $0.to == to && $0.promotion != nil }
    }

    /// A move from the board, the typed entry or a click. In real time it goes at once, and in correspondence it is placed.
    public func place(_ move: Move) async {
        if case .puzzle = surface { return await puzzleMove(move) }
        guard let open, let snap = snapshot, viewPly == nil else { return }
        typedText = ""
        if await tryMove(move) { return }
        do {
            try await open.source.place(move)
            if snap.kind == .realTime, !open.isLocal { sentMove(in: open.id) }
        } catch {
            say(Words.failure(error))
        }
    }

    /// Sends the placed move. The order of the rail is rebuilt, because the player sent a move.
    public func sendPlaced() async {
        guard let open else { return }
        do {
            try await placeTriedFirst()
            try await open.source.send()
            if !open.isLocal { sentMove(in: open.id) }
        } catch {
            say(Words.failure(error))
        }
    }

    public func takeBackPlaced() async {
        guard let open else { return }
        if tried.lines[open.id] != nil {
            await clearTriedLine()
            return
        }
        await open.source.takeBack()
    }

    public func setPremove(_ move: Move?) async {
        await open?.source.premove(move)
    }

    private func sentMove(in id: String) {
        list.sentMove(in: id)
    }

    /// Runs one of the actions the game offers. Resign, abort and a draw accepted are held by the view first.
    public func perform(_ kind: GameActionKind) async {
        dismissNote()
        guard let open, let action = play?.actions.first(where: { $0.kind == kind }), action.isEnabled else { return }
        do {
            switch kind {
            case .send: await sendPlaced()
            case .takeBackMove: await takeBackPlaced()
            case .offerDraw: try await open.source.offerDraw()
            case .askTakeback: try await open.source.askTakeback()
            case .resign: try await open.source.resign()
            case .abort: try await open.source.abort()
            case .acceptDraw: try await open.source.answerOffer(.draw, accept: true)
            case .declineDraw: try await open.source.answerOffer(.draw, accept: false)
            case .acceptTakeback: try await open.source.answerOffer(.takeback, accept: true)
            case .declineTakeback: try await open.source.answerOffer(.takeback, accept: false)
            case .review: _ = await openReview(of: open.id)
            case .clearLine: await clearTriedLine()
            case .claimWin: try await claim(win: true)
            case .claimDraw: try await claim(win: false)
            }
        } catch {
            say(Words.failure(error))
        }
    }

    /// Shows one line in the status line until the game changes.
    func say(_ words: String) {
        statusNote = words
        transientNote = words
        notice = words
        rebuildPlay()
    }

    // Typed moves

    public func type(_ characters: String) {
        typedText += characters
        statusNote = nil
        rebuildPlay()
    }

    public func deleteTyped() {
        guard !typedText.isEmpty else { return }
        typedText.removeLast()
        rebuildPlay()
    }

    public func clearTyped() {
        typedText = ""
        rebuildPlay()
    }

    /// Plays the typed move when it is unique. Otherwise the status line already lists what still matches.
    public func commitTyped() async {
        guard let move = play?.typed.unique else { return }
        await place(move)
    }

    // Looking back

    public func step(_ direction: StepDirection) async {
        switch surface {
        case .game: stepGame(direction)
        case .review, .watch: await stepReplay(direction)
        case .puzzle: await stepPuzzle(direction)
        case .overview: break
        }
    }

    private func stepGame(_ direction: StepDirection) {
        guard let snap = snapshot, !stepTriedLine(direction) else { return }
        let count = liveCount(snap)
        switch direction {
        case .back: lookBack.back(count: count)
        case .forward: lookBack.forward(count: count)
        case .start: lookBack.toStart(count: count)
        case .end: lookBack.goLive(count: count)
        }
        typedText = ""
        statusNote = nil
        rebuildPlay()
    }

    /// A click on a move in the list shows the board after it. The last move is the game as it stands.
    public func showGame(atPly ply: Int) {
        guard case .game = surface, let snap = snapshot, play?.tried == nil else { return }
        lookBack.show(ply, count: liveCount(snap))
        typedText = ""
        statusNote = nil
        rebuildPlay()
    }

    /// A press on a piece while an earlier move shows returns to the game as it stands, and moves nothing.
    @discardableResult
    public func pressedPieceLookingBack() -> Bool {
        guard case .game = surface, let snap = snapshot, snap.result == nil, viewPly != nil else { return false }
        _ = lookBack.press(count: liveCount(snap))
        typedText = ""
        statusNote = nil
        rebuildPlay()
        return true
    }

    var viewPly: Int? { lookBack.ply }

    /// The moves played, leaving out one that is placed and not yet sent.
    func liveCount(_ snap: GameSnapshot) -> Int {
        snap.moves.count - (snap.placedMove != nil && snap.positions.count >= 2 ? 1 : 0)
    }

    public func flipBoard() {
        flipped.toggle()
        rebuildPlay()
        if replaySession != nil { Task { await refreshReplay() } }
        refreshPuzzle()
    }

    // Next and previous

    /// Opens the next game that needs a move, in the server's urgency order and whatever the rows show.
    @discardableResult
    public func openNextGame(reversed: Bool = false) async -> Bool {
        let current: String? = { if case .game(let id) = surface { return id } else { return nil } }()
        guard let id = list.next(after: current, reversed: reversed) else { return false }
        return await openGame(id: id)
    }

    /// Opens the row Cmd-1 to Cmd-9 names. A finished game opens in Review if the lock allows it.
    @discardableResult
    public func openRow(number: Int) async -> Bool {
        let rows = list.shortcutRows
        guard number >= 1, number <= rows.count else { return false }
        return await openRow(rows[number - 1])
    }

    @discardableResult
    public func openRow(_ row: GameRow) async -> Bool {
        switch row.kind {
        case .game: return await openGame(id: row.id)
        case .finished:
            if case .refused(let words) = await openReview(of: row.id) {
                notice = words
                return false
            }
            return true
        case .challenge, .seek: return false
        }
    }

    public func openOverview() async {
        if asksBeforeLeaving({ [self] in await openOverview() }) { return }
        await closeGame()
        closeReplay(announcing: nil)
        surface = .overview
    }
}
