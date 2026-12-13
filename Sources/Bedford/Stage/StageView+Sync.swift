import AppKit
import Board
import Design
import Rules

/// What the board is told when a new model arrives for the game it already shows.
enum BoardChange: Equatable {
    case update
    case arriving(Move)

    /// An opponent's move that the board has not made yet plays as one. Anything else, a step, a takeback, the echo of
    /// the player's own move, only updates.
    static func between(_ old: BoardModel, _ new: BoardModel) -> BoardChange {
        guard old.position.key != new.position.key, let move = new.lastMove, old.placedMove == nil, old.premove == nil,
            !old.viewingEarlier, !new.viewingEarlier, old.position.sideToMove != old.movableSide,
            let after = old.position.applying(move), after.key == new.position.key
        else { return .update }
        return .arriving(move)
    }
}

extension StageView {
    // MARK: Reading the model

    /// Brings every view up to the model. Called from the model's observation, and by hand in a test or a render.
    public func sync() {
        let surface = model.surface
        let leaving = shownBoardID
        takeAskRequest()
        layOutFocus()
        syncPanels()
        boardView.soundMuted = !model.soundIsOn
        var showsBoard = false
        switch surface {
        case .overview:
            leaveBoard()
        case .game:
            if let play = model.play {
                showPlay(play)
                showsBoard = true
            } else {
                leaveBoard()
            }
        case .review, .watch:
            if let replay = model.replay {
                showReplay(replay)
                showsBoard = true
            } else {
                leaveBoard()
            }
        case .puzzle:
            showsBoard = showPuzzle(model.puzzles.state)
        }
        boardView.isHidden = !showsBoard
        syncEvaluationBar(surface)
        if case .review = surface, let replay = model.replay {
            boardView.mateShown = replay.evaluation == nil && !replay.isEvaluating && replay.depth == nil
        } else {
            boardView.mateShown = true
        }
        let theme = model.currentBoardTheme
        let sameBoard = model.boardThemeKey == lastThemeKey
        lastThemeKey = model.boardThemeKey
        boardView.themeGlides = sameBoard
        boardView.theme = theme
        boardView.themeGlides = true
        coordinates.reduceMotion = reduceMotion
        coordinates.themeGlides = sameBoard
        coordinates.theme = theme
        coordinates.themeGlides = true
        boardView.pieceSet = model.pieceSet
        if TakenSprites.pieceSet != model.pieceSet {
            TakenSprites.pieceSet = model.pieceSet
            topStrip.redraw()
            bottomStrip.redraw()
        }
        coordinates.isHidden = !showsBoard
        column.isHidden = !showsBoard || model.recordIsHidden
        column.update()
        header.update()
        topStrip.isHidden = !showsBoard
        bottomStrip.isHidden = !showsBoard
        statusLine.isHidden = !showsBoard
        overviewContainer.isHidden = surface != .overview
        let askToSignIn = surface == .overview && model.railView == .games && Self.needsSignIn(model.session)
        signedOut.isHidden = !askToSignIn
        overview.isHidden = askToSignIn
        showFocus()
        travelSync(leaving: leaving, surface: surface, showsBoard: showsBoard)
        hasSynced = true
        lastSurface = surface
        if surface == .overview { keepFocusOnOverview(askToSignIn) }
        placeStatusLine()
        updateBoardRing()
        wireKeyLoop()
        if showsBoard {
            if let window, window.firstResponder === window { focusPending = true }
            keepFocusOnBoard()
        }
    }

    /// The bar stands beside the board only while Review holds an evaluation, and goes the moment it does not.
    private func syncEvaluationBar(_ surface: Surface) {
        guard case .review = surface, let replay = model.replay, let evaluation = replay.evaluation else {
            evaluationBar.show(share: nil)
            return
        }
        let reading = EvaluationReading.make(evaluation.score)
        evaluationBar.whiteIsAtBottom = replay.board.orientation == .white
        evaluationBar.show(share: reading.whiteShare, words: reading.spoken)
    }

    /// The status line always shares the player's row, so the name and the clock keep their places from seek to result
    /// (P3). It takes what the name leaves, never less than half the row, and its words
    /// truncate before its buttons do. The name truncates for it.
    func placeStatusLine() {
        let g = geometry
        let origin = contentOrigin
        func moved(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: origin.x, dy: origin.y) }
        if focusIsLaidOut { return placeFocusLine() }
        let gap = StageMetrics.textGap
        let left = bottomStrip.naturalWidth
        let needed = statusLine.requiredWidth
        let asking = pendingAsk != nil || model.leaveAsk
        let width = g.bottomStrip.width - bottomStrip.reservedForClock
        let leftover = (width - left - 2 * gap).rounded(.down)
        let room = needed > 0 ? asking ? width - gap : max(leftover, (width / 2 - gap).rounded(.down), min(statusLine.leastWidth, width - gap - StageMetrics.leastName)) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        statusInline = true
        statusLine.isInline = true
        bottomStrip.frame = moved(g.bottomStrip)
        statusLine.frame = moved(CGRect(
            x: g.bottomStrip.minX + width - gap - room, y: g.bottomStrip.minY, width: room, height: g.bottomStrip.height))
        bottomStrip.reservedRight = room > 0 ? room + gap : 0
        CATransaction.commit()
    }

    private static func needsSignIn(_ session: SessionState) -> Bool {
        switch session {
        case .signedOut, .signingIn: true
        case .signedIn, .unreachable: false
        }
    }

    /// With no game open the overview has the keyboard, unless the rail or an overlay already does.
    private func keepFocusOnOverview(_ signedOutShown: Bool) {
        guard !overlayIsOpen, let window else { return }
        let responder = window.firstResponder
        if signedOutShown {
            let stops = signedOut.focusStops
            if let responder, stops.contains(where: { $0 === responder }) { return }
            if let view = responder as? NSView, view.isDescendant(of: railContainer) { return }
            if let first = stops.first { window.makeFirstResponder(first) }
            return
        }
        if responder === overview { return }
        if let view = responder as? NSView, view.isDescendant(of: railContainer) { return }
        window.makeFirstResponder(overview)
    }

    private func syncPanels() {
        let animate = hasSynced && window != nil && !reduceMotion
        let held = window?.firstResponder as? NSView
        railContainer.set(shown: model.railIsShown, animated: animate)
        rail.refresh()
        if let held { keepFocus(from: held) }
    }

    /// AppKit drops the keyboard when the view that holds it is hidden. A part of the sidebar that hides this way hands
    /// it on, so the arrow keys never go nowhere: to the board, or to the overview when no game is open. Moves' own list
    /// hands it to Moves' line in the rail.
    private func keepFocus(from held: NSView) {
        guard !overlayIsOpen, let window, held.isDescendant(of: railContainer) else { return }
        let sidebarGone = !model.railIsShown
        guard sidebarGone || (held.isHiddenOrHasHiddenAncestor && window.firstResponder === window) else { return }
        if model.surface == .overview {
            window.makeFirstResponder(nil)
        } else {
            focusPending = true
        }
    }

    func leaveBoard() {
        shownBoardID = nil
        pendingAsk = nil
        pendingStatus?.cancel()
        pendingStatus = nil
        cancelClockTimer?()
        cancelClockTimer = nil
        topStrip.apply(nil)
        bottomStrip.apply(nil)
    }

    // MARK: A game in play

    private func showPlay(_ play: PlayState) {
        let id = "play." + play.gameID
        let isNew = shownBoardID != id
        let stripsShowDetails = model.stripsShowDetails
        topStrip.showsDetails = stripsShowDetails
        bottomStrip.showsDetails = stripsShowDetails
        topStrip.apply(play.top, newGame: isNew)
        bottomStrip.apply(play.bottom, newGame: isNew)
        coordinates.orientation = play.board.orientation
        if isNew {
            pendingAsk = nil
            boardView.clearNotes()
        }
        let arrived = syncBoard(id: id, gameID: play.gameID, play.board, plyCount: play.plyCount, isLocal: play.isLocal, moves: play.moves)
        lastSyncPlayedMove = arrived
        let hadBefore = hadResult[play.gameID]
        let hasResult = play.result != nil && !play.isViewingEarlier
        if pendingAsk != nil, !play.actions.contains(where: { $0.kind == pendingAsk && $0.isEnabled }) { pendingAsk = nil }
        let ending = hasResult && hadBefore == false
        applyStatus(statusContent(for: play), delay: ending && arrived ? Motion.resultBeat : 0, arrival: ending)
        if play.result != nil { hadResult[play.gameID] = true } else if !play.isViewingEarlier { hadResult[play.gameID] = false }
        if ending { scheduleReview(of: play.gameID, landed: arrived) }
        if ending, play.board.position.isCheckmate, window != nil { rail.plate.playHandshake(reduceMotion: reduceMotion) }
        armClockTimer()
    }

    func statusContent(for play: PlayState) -> StatusLineView.Content {
        if model.leaveAsk {
            return StatusLineView.Content(
                text: AskWords.leave, actions: [.init(id: "leave.confirm", title: "Leave"), .init(id: "leave.cancel", title: "Stay")])
        }
        if let ask = pendingAsk, let action = play.actions.first(where: { $0.kind == ask }), let words = tapQuestion(ask) {
            return StatusLineView.Content(
                text: words.question,
                actions: [.init(id: "ask.confirm", title: words.yes), .init(id: "ask.cancel", title: "Cancel")])
        }
        if let ask = pendingAsk, let action = play.actions.first(where: { $0.kind == ask }) {
            let verb = ask == .abort ? "Abort the game?" : ask == .claimWin ? "Claim the win?" : "Resign the game?"
            return StatusLineView.Content(
                text: verb + " Hold the button or Return for one second.",
                actions: [
                    .init(id: "ask.confirm", title: action.title, hold: Motion.hold),
                    .init(id: "ask.cancel", title: "Cancel"),
                ])
        }
        if play.isViewingEarlier, play.result == nil {
            return StatusLineView.Content(text: play.statusLine, actions: [.init(id: "back.now", title: "Back to now", isPrimary: play.hasMovedOn)])
        }
        let isResult = play.result.map { $0.statusLine == play.statusLine } ?? false
        let shown = play.actions.filter { Self.statusKinds.contains($0.kind) }
        return StatusLineView.Content(
            text: play.statusLine, isResult: isResult,
            actions: shown.map {
                .init(id: $0.kind.rawValue, title: $0.title, isEnabled: $0.isEnabled, hold: $0.hold, isPrimary: $0.kind == .send)
            })
    }

    /// Send and Take back for a placed move, and Accept and Decline for an offer. Draw, Take back and Resign sit at the
    /// foot of the record, and in the Game menu.
    nonisolated static let statusKinds: Set<GameActionKind> = [
        .send, .takeBackMove, .acceptDraw, .declineDraw, .acceptTakeback, .declineTakeback, .claimWin, .claimDraw, .clearLine,
    ]

    func applyStatus(_ content: StatusLineView.Content, delay: TimeInterval, arrival: Bool = false) {
        if let pending = pendingStatus {
            if pending.content == content { return }
            pending.cancel()
            pendingStatus = nil
        }
        guard delay > 0 else {
            statusLine.apply(content, arrival: arrival && !reduceMotion)
            return
        }
        let cancel = schedule(delay) { [weak self] in
            guard let self else { return }
            self.pendingStatus = nil
            self.statusLine.apply(content, arrival: !self.reduceMotion)
            if self.focusIsLaidOut {
                self.showFocus()
                self.placeStatusLine()
            }
        }
        pendingStatus = (content, cancel)
    }

    // MARK: Review and Watch

    private func showReplay(_ replay: ReplayState) {
        let id = "replay." + replay.id
        let isNew = shownBoardID != id
        topStrip.showsDetails = model.stripsShowDetails
        bottomStrip.showsDetails = model.stripsShowDetails
        topStrip.apply(replay.top, newGame: isNew)
        bottomStrip.apply(replay.bottom, newGame: isNew)
        coordinates.orientation = replay.board.orientation
        pendingAsk = nil
        let playing = replay.watch?.isPlaying == true
        let old = boardView.model
        if isNew {
            focusPending = true
            boardView.clearNotes()
            boardView.setModel(replay.board, animated: false)
        } else if playing, case .arriving(let move) = replayChange(old, replay.board) {
            boardView.playArrivingMove(move, resulting: replay.board)
        } else {
            boardView.setModel(replay.board, animated: false)
        }
        shownBoardID = id
        applyStatus(StatusLineView.Content(text: replay.statusLine), delay: 0)
        armClockTimer()
    }

    /// In Watch the opponent is whoever moves, so any single move forward plays as an arrival.
    private func replayChange(_ old: BoardModel, _ new: BoardModel) -> BoardChange {
        guard old.position.key != new.position.key, let move = new.lastMove, let after = old.position.applying(move),
            after.key == new.position.key
        else { return .update }
        return .arriving(move)
    }

    // MARK: The board

    /// Returns whether an opponent's move was played in.
    private func syncBoard(
        id: String, gameID: String, _ new: BoardModel, plyCount: Int, isLocal: Bool, moves: [MoveRow]
    ) -> Bool {
        defer {
            shownBoardID = id
            if !isLocal, !new.viewingEarlier { model.seen.drew(plyCount, in: gameID) }
        }
        guard shownBoardID == id else {
            focusPending = true
            if let earlier = unseen(new, plyCount: plyCount, seen: model.seen[gameID], isLocal: isLocal, moves: moves) {
                boardView.setModel(earlier.before, animated: false)
                boardView.showUnseenMove(earlier.move, resulting: new)
                return true
            }
            boardView.setModel(new, animated: false)
            return false
        }
        if let target = boardView.unseenTarget, target.position.key == new.position.key {
            boardView.unseenTarget = new
            return false
        }
        switch BoardChange.between(boardView.model, new) {
        case .arriving(let move):
            boardView.playArrivingMove(move, resulting: new)
            return true
        case .update:
            let stepped = new.viewingEarlier || boardView.model.viewingEarlier
            if model.play?.tried?.stepped == true {
                boardView.setModel(new, animated: false)
            } else if stepped {
                boardView.stepModel(new)
            } else {
                boardView.setModel(new, animated: true)
            }
            return false
        }
    }

    /// A game opened with a move the player has not seen shows the position before it, then plays it. The earlier
    /// position is rebuilt from the record, so a game that began elsewhere than the usual start simply cuts.
    func unseen(
        _ new: BoardModel, plyCount: Int, seen: Int?, isLocal: Bool, moves: [MoveRow]
    ) -> (before: BoardModel, move: Move)? {
        guard !isLocal, !new.viewingEarlier, !new.isFinished, plyCount >= 1, let last = new.lastMove,
            new.movableSide == new.position.sideToMove, new.placedMove == nil
        else { return nil }
        if let seen, seen >= plyCount { return nil }
        let sans = moves.flatMap { [$0.white, $0.black] }.compactMap { $0 }
        guard sans.count == plyCount else { return nil }
        var position = Position.start
        var trail: [Move] = []
        for san in sans.prefix(plyCount - 1) {
            guard let move = position.move(san: san), let next = position.applying(move) else { return nil }
            trail.append(move)
            position = next
        }
        guard position.applying(last)?.key == new.position.key else { return nil }
        var before = new
        before.position = position
        before.lastMove = trail.last
        before.checkSquare = Presenter.checkSquare(position)
        return (before, last)
    }

    // MARK: Clocks

    /// One timer, armed for the next moment a visible clock's text or low-time state changes. Nothing repeats.
    func armClockTimer() {
        cancelClockTimer?()
        cancelClockTimer = nil
        guard windowShows, !topStrip.isHidden || !bottomStrip.isHidden else { return }
        let waits = [topStrip.nextChange(), bottomStrip.nextChange()].compactMap { $0 }
        guard let wait = waits.min() else { return }
        clockTimerArms += 1
        let seconds = Double(wait.components.seconds) + Double(wait.components.attoseconds) / 1e18
        cancelClockTimer = schedule(seconds) { [weak self] in
            guard let self else { return }
            self.cancelClockTimer = nil
            self.refreshClocks()
        }
    }

    public func refreshClocks() {
        topStrip.refreshClock()
        bottomStrip.refreshClock()
        armClockTimer()
    }

    // MARK: The end of a game

    /// After the result's beat and its dead time, Review opens by itself. If the lock refuses, the status line says why.
    private func scheduleReview(of id: String, landed: Bool) {
        guard reviewScheduled.insert(id).inserted else { return }
        let wait = (landed ? Motion.resultBeat : 0) + Motion.resultDead
        cancelReview?()
        cancelReview = schedule(wait) { [weak self] in
            guard let self, self.model.surface == .game(id) else { return }
            Task { @MainActor in _ = await self.model.openReview(of: id) }
        }
    }
}
