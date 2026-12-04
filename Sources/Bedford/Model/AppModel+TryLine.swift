import Board
import Game
import Rules

/// The lines being tried, one a game, kept while the app runs.
struct TriedLines {
    var lines: [String: TryLine] = [:]
    /// The lock hears of each change in the order it was made.
    var lockTask: Task<Void, Never>?
}

extension AppModel {
    // What a line may do

    /// A line is tried in a correspondence game or in a game on this Mac, and never in a real-time game.
    func canTryLine(_ snap: GameSnapshot) -> Bool {
        snap.result == nil && snap.sendState != .sending && snap.kind != .realTime
    }

    private func realGame(_ snap: GameSnapshot) -> (count: Int, position: Position) {
        let pending = snap.placedMove != nil && snap.positions.count >= 2
        let count = snap.moves.count - (pending ? 1 : 0)
        return (count, snap.positions[count])
    }

    /// Whether the game itself takes a move at the real position: the player's own, placed and then sent.
    private func gamePlaces(at position: Position, _ snap: GameSnapshot, isLocal: Bool) -> Bool {
        snap.kind == .correspondence && (isLocal || position.sideToMove == snap.playerSide)
    }

    public var canStartTriedLine: Bool {
        guard case .game = surface, let open, let snap = snapshot, viewPly == nil else { return false }
        return canTryLine(snap) && tried.lines[open.id] == nil
    }

    // Changing the line

    /// On this Mac a move is played on release, so the line is opened first. In correspondence any move starts one,
    /// and the status line says how.
    public func startTriedLine() {
        guard canStartTriedLine, let open, let snap = snapshot else { return }
        if snap.kind == .local {
            let real = realGame(snap)
            tried.lines[open.id] = TryLine(base: real.position, basePly: real.count)
            statusNote = nil
        } else {
            statusNote = TryLineWords.how
        }
        typedText = ""
        rebuildPlay()
    }

    /// Takes a move into the tried line when it belongs there. False leaves the move to the game.
    func tryMove(_ move: Move) async -> Bool {
        guard let open, let snap = snapshot, canTryLine(snap) else { return false }
        let real = realGame(snap)
        let placesHere = gamePlaces(at: real.position, snap, isLocal: open.isLocal)
        if var line = tried.lines[open.id] {
            if line.cursor == 0, placesHere {
                guard UCI.normalize(move.uci, in: line.base) != nil else { return false }
                tried.lines[open.id] = nil
                await tellLock(ofLineIn: open.id).value
                return false
            }
            guard line.play(move) else {
                rebuildPlay()
                return true
            }
            await keep(line, in: open.id)
            return true
        }
        var line = TryLine(base: real.position, basePly: real.count)
        if let placed = snap.placedMove, snap.sendState == .placed {
            guard line.play(placed), line.play(move) else { return false }
        } else {
            guard snap.kind == .correspondence, !placesHere, line.play(move) else { return false }
        }
        await keep(line, in: open.id)
        return true
    }

    private func keep(_ line: TryLine, in id: String) async {
        tried.lines[id] = line
        statusNote = nil
        await tellLock(ofLineIn: id).value
        rebuildPlay()
    }

    /// Escape: the whole line goes, and with it the placed move it began with.
    public func clearTriedLine() async {
        guard let open, tried.lines[open.id] != nil else { return }
        tried.lines[open.id] = nil
        typedText = ""
        statusNote = nil
        await tellLock(ofLineIn: open.id).value
        rebuildPlay()
        if snapshot?.sendState == .placed { await open.source.takeBack() }
    }

    func forgetTriedLine(_ id: String) {
        guard tried.lines[id] != nil else { return }
        tried.lines[id] = nil
        tellLock(ofLineIn: id)
    }

    /// A line for a game the list no longer holds would stand in the lock for good.
    func pruneTriedLines() {
        let listed = Set(list.games.map(\.id))
        for id in Array(tried.lines.keys) where !listed.contains(id) && id != open?.id { forgetTriedLine(id) }
    }

    /// Every position of the line stands in the lock as a placed position does. A game on this Mac is not the
    /// lock's to know, as its placed moves are not.
    @discardableResult
    private func tellLock(ofLineIn id: String) -> Task<Void, Never> {
        let isLocal = open?.id == id && open?.isLocal == true
        let positions = tried.lines[id]?.positions ?? []
        let lock = self.lock
        let earlier = tried.lockTask
        let task = Task {
            await earlier?.value
            guard !isLocal else { return }
            await lock.setTriedPositions(gameID: id, positions: positions)
        }
        tried.lockTask = task
        return task
    }

    // Following the real game

    /// The real game moved, or the game was opened again. A line whose next moves were played goes on from there,
    /// and any other change clears it.
    func followTriedLine(_ snap: GameSnapshot, first: Bool) {
        guard let open, var line = tried.lines[open.id] else { return }
        let id = open.id
        let refused: Bool = { if case .refused = snap.sendState { return true } else { return false } }()
        if snap.result != nil || refused {
            forgetTriedLine(id)
            return
        }
        let real = realGame(snap)
        guard real.count >= line.basePly, snap.positions[line.basePly] == line.base else {
            forgetTriedLine(id)
            statusNote = TryLineWords.cleared
            return
        }
        let since = Array(snap.moves[line.basePly..<real.count])
        if since.count >= line.count, line.count > 0 || !since.isEmpty {
            forgetTriedLine(id)
            if !since.starts(with: line.moves) || line.count == 0 { statusNote = TryLineWords.cleared }
            return
        }
        guard line.moves.starts(with: since) else {
            forgetTriedLine(id)
            statusNote = TryLineWords.cleared
            return
        }
        line.advance(by: since.count)
        tried.lines[id] = line
        guard let next = line.moves.first, gamePlaces(at: line.base, snap, isLocal: open.isLocal) else {
            if !since.isEmpty { tellLock(ofLineIn: id) }
            return
        }
        if line.count == 1, snap.placedMove == next {
            forgetTriedLine(id)
            return
        }
        if !since.isEmpty { tellLock(ofLineIn: id) }
        if snap.placedMove != next, !since.isEmpty || first {
            let source = open.source
            Task { try? await source.place(next) }
        }
    }

    /// Return sends the line's first move. The game holds it as placed already, unless it only just became the player's.
    func placeTriedFirst() async throws {
        guard let open, let snap = snapshot, let line = tried.lines[open.id], let next = line.moves.first,
            gamePlaces(at: line.base, snap, isLocal: open.isLocal), snap.placedMove != next
        else { return }
        try await open.source.place(next)
    }

    // Stepping

    /// Left and Right walk the line. False hands the step to the game's own moves.
    func stepTriedLine(_ direction: StepDirection) -> Bool {
        guard let id = open?.id, var line = tried.lines[id], viewPly == nil, snapshot?.result == nil else { return false }
        let moved: Bool
        switch direction {
        case .back: moved = line.step(to: line.cursor - 1)
        case .forward: moved = line.step(to: line.cursor + 1)
        case .end: moved = line.step(to: line.count)
        case .start:
            _ = line.step(to: 0)
            tried.lines[id] = line
            return false
        }
        guard moved else { return false }
        tried.lines[id] = line
        typedText = ""
        statusNote = nil
        rebuildPlay()
        return true
    }

    // Reading the line

    /// The position a typed move is read in while a line is tried or could begin, or nil when the game reads it.
    func triedTypingPosition(_ snap: GameSnapshot) -> Position? {
        guard let open, canTryLine(snap) else { return nil }
        let real = realGame(snap)
        let placesHere = gamePlaces(at: real.position, snap, isLocal: open.isLocal)
        if let line = tried.lines[open.id] { return line.cursor == 0 && placesHere ? nil : line.shown }
        if snap.sendState == .placed, snap.placedMove != nil { return snap.current }
        if snap.kind == .correspondence, !placesHere { return snap.current }
        return nil
    }

    /// With a move placed, a piece of the other side moves from the position after it.
    func triedPosition(holding square: Square, on board: BoardModel) -> Position {
        guard board.triesLine, let placed = board.placedMove, let after = board.position.applying(placed),
            after.piece(at: square)?.side == after.sideToMove
        else { return board.position }
        return after
    }

    /// Lays the line over the game as the views read it: the board at the line's cursor, the tried moves after the
    /// game's moves, and the status line naming the one move Return would send.
    func showTriedLine(in state: inout PlayState, snap: GameSnapshot, viewing: Int?) {
        let live = canTryLine(snap) && viewing == nil
        state.board.triesLine = live && snap.kind == .correspondence
        guard let line = tried.lines[state.gameID], snap.result == nil else { return }
        let real = realGame(snap)
        let sends = line.moves.first.flatMap { move in
            gamePlaces(at: line.base, snap, isLocal: state.isLocal) ? TryLineWords.numbered(move, in: line.base) : nil
        }
        state.moves = Presenter.moveRows(
            start: snap.positions[0], moves: Array(snap.moves.prefix(real.count)) + line.moves,
            positions: Array(snap.positions.prefix(real.count + 1)) + line.positions)
        state.tried = TriedLineState(
            count: line.count, cursor: viewing == nil ? line.cursor : 0, firstPly: real.count + 1, sends: sends,
            stepped: line.stepped)
        state.plyCount = real.count + line.count
        guard viewing == nil else { return }

        state.ply = real.count + line.cursor
        state.board.position = line.shown
        state.board.placedMove = nil
        state.board.premove = nil
        state.board.triedMove = line.shownMove
        if line.cursor > 1 { state.board.lastMove = nil }
        state.board.checkSquare = Presenter.checkSquare(line.shown)
        state.board.kind = .correspondence
        state.board.triesLine = live
        if state.isLocal { state.board.movableSide = live ? line.shown.sideToMove : nil }

        let busy = snap.sendState == .sending
        var kept = state.actions.filter { $0.kind != .send && $0.kind != .takeBackMove }
        let placedBelow = sends != nil && snap.sendState == .placed
        if let sends { kept.insert(GameAction(kind: .send, title: "Send \(sends)", isEnabled: !busy, hold: nil), at: 0) }
        kept.append(GameAction(kind: .clearLine, title: placedBelow ? "Take back all" : "Clear beta", isEnabled: !busy, hold: nil))
        state.actions = kept

        let offered = snap.offers.drawOfferedBy != nil || snap.offers.takebackProposedBy != nil
        if statusNote == nil, snap.notice == nil, state.typed.isEmpty, !busy, !offered {
            state.statusLine = TryLineWords.status(count: line.count, sends: sends, placedBelow: placedBelow)
        }
    }
}
