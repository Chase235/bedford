import AppKit
import Board
import Rules

extension StageView: BoardDelegate {
    // MARK: What the board asks

    public func board(_ board: BoardView, legalDestinationsFrom square: Square) -> Set<Square> {
        model.legalDestinations(from: square)
    }

    public func board(_ board: BoardView, didMake move: Move, dragged: Bool) {
        if board.model.premove == move {
            Task { await model.setPremove(move) }
        } else {
            Task { await model.place(move) }
        }
    }

    /// The board draws the picker and takes Q, R, B, N and Escape itself.
    public func board(_ board: BoardView, needsPromotionFrom from: Square, to: Square) {}

    public func boardDidPressEscape(_ board: BoardView) { handleEscape() }

    public func boardDidTakeBackPlacedMove(_ board: BoardView) {
        Task { await model.takeBackPlaced() }
    }

    public func boardDidClearPremove(_ board: BoardView) {
        Task { await model.setPremove(nil) }
    }

    public func boardDidRefuseMove(_ board: BoardView) { model.moveRefused() }

    public func boardDidPress(_ board: BoardView) { model.dismissNote() }

    public func boardDidPressPieceLookingBack(_ board: BoardView) { model.pressedPieceLookingBack() }

    // MARK: Escape

    /// One Escape lets go of one thing, nearest first: a question the status line asks, what the board holds, typed
    /// letters, a placed move, a premove, then focus. With nothing to let go, and in Review, Watch and a puzzle, it shows
    /// all games.
    public func handleEscape() {
        guard !overlayIsOpen else { return }
        if model.leaveAsk {
            model.stayInGame()
            sync()
            return
        }
        if pendingAsk != nil {
            pendingAsk = nil
            sync()
            return
        }
        if boardView.isHolding {
            boardView.escape()
            return
        }
        if case .puzzle = model.surface, model.puzzles.wrongMove != nil {
            Task { await model.takeBackPuzzleMove() }
            return
        }
        if let play = model.play, case .game = model.surface {
            if !play.typed.isEmpty {
                model.clearTyped()
                return
            } else if play.tried != nil {
                Task { await model.clearTriedLine() }
                return
            } else if play.board.placedMove != nil {
                boardView.takeBackPlacedMove()
                Task { await model.takeBackPlaced() }
                return
            } else if play.board.premove != nil {
                Task { await model.setPremove(nil) }
                return
            }
        }
        if model.focusIsOn {
            model.leaveFocus()
            return
        }
        Task { await run(.openOverview) }
    }

    // MARK: The status line's buttons

    func statusAction(_ id: String) {
        switch id {
        case "ask.confirm":
            guard let kind = pendingAsk else { return }
            pendingAsk = nil
            Task { await model.perform(kind) }
        case "ask.cancel":
            pendingAsk = nil
            sync()
        case "leave.confirm":
            Task { await model.leaveGame() }
        case "leave.cancel":
            model.stayInGame()
            sync()
        case "back.now":
            Task { await model.step(.end) }
        default:
            if puzzleStatusAction(id) { return }
            guard let kind = GameActionKind(rawValue: id) else { return }
            if kind == .takeBackMove { boardView.takeBackPlacedMove() }
            Task { await model.perform(kind) }
        }
    }

    // MARK: Commands

    /// Whether a command can run now. A command whose key is a bare key waits for the board or a button to have the
    /// keyboard, so it never takes a key from a field.
    public func canRun(_ id: CommandID) -> Bool {
        guard let command = model.command(id), command.isAvailable else { return false }
        if let shortcut = command.shortcut, shortcut.modifiers.isEmpty { return keyboardIsOnStage }
        return true
    }

    var keyboardIsOnStage: Bool {
        guard let responder = window?.firstResponder else { return false }
        if responder === boardView { return true }
        return statusLine.buttons.contains { $0 === responder }
    }

    /// Runs a command the way the menu does. Resigning and aborting ask first, and a typed move plays through the board.
    public func run(_ id: CommandID) async {
        guard model.command(id)?.isAvailable == true else { return }
        switch id {
        case .sendMove:
            if model.play?.typed.unique != nil { playTypedMove() } else { await model.run(id) }
        case .takeBackMove:
            boardView.takeBackPlacedMove()
            await model.run(id)
        case .resign, .abort:
            pendingAsk = id == .abort ? .abort : .resign
            sync()
        case .claimWin:
            pendingAsk = .claimWin
            sync()
        case .toggleSound:
            await model.run(id)
            boardView.soundMuted = !model.soundIsOn
        default:
            await model.run(id)
        }
    }

    func playTypedMove() {
        guard let move = model.play?.typed.unique else { return }
        boardView.playTypedMove(move)
        Task { await model.place(move) }
    }

    // MARK: Keys

    static let typedCharacters = Set("abcdefghKQRBNOoxX012345678-=+#")

    public override func keyDown(with event: NSEvent) {
        if !handle(key: event.keyCode, flags: event.modifierFlags, characters: event.characters, isRepeat: event.isARepeat, down: true) {
            super.keyDown(with: event)
        }
    }

    public override func keyUp(with event: NSEvent) {
        if !handle(key: event.keyCode, flags: event.modifierFlags, characters: event.characters, isRepeat: false, down: false) {
            super.keyUp(with: event)
        }
    }

    /// Keys the board leaves to the responder chain. Returns whether the stage took it.
    func handle(key code: UInt16, flags raw: NSEvent.ModifierFlags, characters: String?, isRepeat: Bool, down: Bool) -> Bool {
        let flags = raw.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        if flags.contains(.command) || flags.contains(.control) { return false }
        if code == 48, flags.isSubset(of: [.shift]) {
            if down { moveFocus(backwards: flags.contains(.shift)) }
            return true
        }
        let inGame: Bool = { if case .game = model.surface { return model.play != nil } else { return false } }()
        let inReplay: Bool = { if case .review = model.surface { return true }; if case .watch = model.surface { return true }; if case .puzzle = model.surface { return true }; return false }()
        guard inGame || inReplay else { return false }
        switch code {
        case 36, 76:
            guard inGame else { return false }
            return returnKey(down: down, isRepeat: isRepeat)
        case 53:
            guard down, !isRepeat else { return true }
            handleEscape()
            return true
        case 51, 117:
            guard inGame, down, !(model.play?.typed.isEmpty ?? true) else { return false }
            model.deleteTyped()
            return true
        case 123, 124, 125, 126:
            guard flags.isEmpty else { return false }
            guard down else { return true }
            let direction: StepDirection = code == 123 ? .back : code == 124 ? .forward : code == 126 ? .start : .end
            Task { await model.step(direction) }
            return true
        default:
            guard inGame, down, flags.isSubset(of: [.shift]), let text = characters, text.count == 1,
                let character = text.first, Self.typedCharacters.contains(character), !isRepeat
            else { return false }
            model.type(text)
            return true
        }
    }

    /// Return plays a typed move, sends a placed one, or holds the offered button that needs a hold.
    private func returnKey(down: Bool, isRepeat: Bool) -> Bool {
        let button = statusLine.buttons.first { $0.hold != nil && $0.isEnabled }
        if !down {
            guard let button, button.hold?.isHolding == true else { return false }
            button.endPress()
            return true
        }
        if isRepeat { return true }
        if model.play?.typed.unique != nil {
            playTypedMove()
            return true
        }
        if model.command(.sendMove)?.isAvailable == true {
            Task { await model.run(.sendMove) }
            return true
        }
        guard let button else { return false }
        button.beginPress()
        return true
    }

    // MARK: Focus

    func keepFocusOnBoard() {
        guard focusPending, !overlayIsOpen, let window else { return }
        focusPending = false
        window.makeFirstResponder(boardView)
    }

    /// An overlay takes the keyboard when it opens and hands it back when it closes.
    public func overlayWillOpen() {
        guard !overlayIsOpen else { return }
        overlayIsOpen = true
        overlayReturn = window?.firstResponder
    }

    public func overlayDidClose() {
        guard overlayIsOpen else { return }
        overlayIsOpen = false
        let target: NSResponder? = boardView.isHidden ? overlayReturn : boardView
        if let target { window?.makeFirstResponder(target) }
        overlayReturn = nil
    }

    /// What Tab visits, in order: the board, the status line's buttons, the sidebar's list, the Moves line, the move list
    /// and its foot's buttons, and the plate. With no game open it is the overview and the sidebar.
    func focusStops() -> [FocusStop] {
        var stops: [FocusStop] = []
        if model.surface == .overview {
            if !header.chips.isHidden { stops.append(.view(header.chips)) }
            if !signedOut.isHidden && !overviewContainer.isHidden {
                stops += signedOut.focusStops.map { .view($0) }
            } else if !overview.isHidden && !overviewContainer.isHidden {
                stops.append(.view(overview))
            }
        } else {
            stops.append(.board)
            stops += statusLine.buttons.filter(\.isEnabled).map { .view($0) }
            if focusIsLaidOut { return stops + [.view(leaveFocus)] }
            if !column.isHidden {
                stops += column.focusStops.map { .view($0) }
                stops.append(.record)
                stops += record.foot.focusStops.map { .view($0) }
            }
            stops += [header.swatches, header.turn, header.focus].map { .view($0) }
        }
        stops.append(.view(header.search))
        if model.railIsShown {
            stops.append(.rail)
            stops.append(.settings)
        }
        return stops
    }

    enum FocusStop {
        case board, rail, movesLine, settings, record
        case view(NSView)
    }

    private func holds(_ stop: FocusStop) -> Bool {
        let responder = window?.firstResponder
        switch stop {
        case .board: return responder === boardView
        case .rail: return responder === rail
        case .movesLine: return responder === rail.movesButton
        case .settings: return responder === rail.settingsButton
        case .record: return responder === record
        case .view(let view): return responder === view
        }
    }

    /// Tab and Shift-Tab. The ring shows on the board only when the keyboard put the focus there.
    func moveFocus(backwards: Bool) {
        guard let window, !overlayIsOpen else { return }
        FocusVisibility.set(true)
        let stops = focusStops()
        guard !stops.isEmpty else { return }
        let here = stops.firstIndex(where: holds)
        let step = backwards ? -1 : 1
        let start = here ?? (backwards ? 0 : -1)
        for offset in 1...stops.count {
            let next = stops[((start + step * offset) % stops.count + stops.count) % stops.count]
            let taken: Bool
            switch next {
            case .board: taken = window.makeFirstResponder(boardView)
            case .rail: taken = rail.focusList()
            case .movesLine: taken = rail.focusMovesLine()
            case .settings: taken = rail.focusSettings()
            case .record: taken = record.focusRecord()
            case .view(let view): taken = window.makeFirstResponder(view)
            }
            if taken {
                if case .board = next { boardRing.isHidden = !FocusVisibility.isVisible } else { boardRing.isHidden = true }
                return
            }
        }
    }

    /// pli's ring round the board, shown while the keyboard put the focus there and gone when it leaves.
    func updateBoardRing() {
        guard !boardRing.isHidden, window?.firstResponder !== boardView else { return }
        boardRing.isHidden = true
    }

    /// Tab walks the board, the status line's buttons, then the record foot's, and back to the board.
    func wireKeyLoop() {
        let footButtons: [NSView] = record.isHidden || railContainer.isHidden ? [] : record.foot.focusStops
        let chain: [NSView] = statusLine.buttons + footButtons
        boardView.nextKeyView = chain.first
        for (index, button) in chain.enumerated() {
            button.nextKeyView = index + 1 < chain.count ? chain[index + 1] : boardView
        }
    }
}

extension StageView: FocusRingHost {
    func focusVisibilityChanged() {
        boardRing.isHidden = !(FocusVisibility.isVisible && window?.firstResponder === boardView)
    }
}
