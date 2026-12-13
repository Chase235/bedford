import Board
import FairPlay
import Foundation
import Review
import Rules

extension AppModel {
    // Opening

    /// Opens the next puzzle near the player's rating. A puzzle holds only what the bundle holds, so it asks the lock for nothing.
    @discardableResult
    public func openNextPuzzle() async -> ReplayOutcome {
        if puzzles.lesson != nil, case .puzzle = surface {
            await advanceLesson()
            return .opened
        }
        let desk = puzzles
        var leftUnsolved = false
        if let open = desk.run, open.phase == .solving {
            desk.skipped.insert(open.puzzle.id)
            leftUnsolved = true
        }
        let passed = desk.ledger.played.union(desk.skipped)
        guard let set = desk.puzzleSet(), let entry = set.next(near: desk.rating.rating, played: passed),
            let puzzle = try? set.puzzle(entry)
        else {
            notice = PuzzleWords.unreadable
            return .refused(PuzzleWords.unreadable)
        }
        let outcome = await openPuzzle(puzzle)
        if leftUnsolved, outcome == .opened, let run = desk.run, run.phase == .solving {
            desk.note = "\(PuzzleWords.skipped) \(PuzzleWords.find(run.puzzle.solver))"
            refreshPuzzle()
        }
        return outcome
    }

    func openPuzzle(_ puzzle: Puzzle, lesson: Lesson? = nil, oracle: (any PuzzleOracle)? = nil) async -> ReplayOutcome {
        if asksBeforeLeaving({ [self] in _ = await openPuzzle(puzzle, lesson: lesson, oracle: oracle) }) { return .refused(AskWords.leave) }
        openGeneration += 1
        let mine = openGeneration
        let swap = await swapBoard()
        defer { swap.end() }
        guard mine == openGeneration else { return .opened }
        let desk = puzzles
        desk.run = PuzzleRun(puzzle: puzzle, oracle: oracle)
        desk.lesson = lesson
        desk.viewPly = nil
        desk.note = nil
        desk.wrongMove = nil
        desk.change = nil
        var before = BoardModel(position: puzzle.record.start, orientation: orientation(for: puzzle))
        before.checkSquare = Presenter.checkSquare(puzzle.record.start)
        desk.arrival = PuzzleState.Arrival(before: before, move: puzzle.record.moves[0].move)
        surface = .puzzle(puzzle.id)
        railView = lesson == nil ? .puzzles : .journeys
        refreshPuzzle()
        return .opened
    }

    private func orientation(for puzzle: Puzzle) -> Side { flipped ? puzzle.solver.opposite : puzzle.solver }

    // Solving

    func puzzleDestinations(from square: Square) -> Set<Square> {
        guard let run = puzzles.run, run.isSolversTurn, puzzles.viewPly == nil, let position = run.positions.last else { return [] }
        return Set(position.legalMoves(from: square).map(\.to))
    }

    /// The solver's move from the board. A wrong move stays on its square until the solver takes it back, and the
    /// first one counts, once.
    public func puzzleMove(_ move: Move) async {
        guard var run = puzzles.run, puzzles.wrongMove == nil else { return }
        let desk = puzzles
        let position = run.positions.last
        let step = run.play(move)
        desk.run = run
        desk.arrival = nil
        if step != .ignored, var lesson = desk.lesson, lesson.hint != nil {
            lesson.hint = nil
            desk.lesson = lesson
        }
        switch step {
        case .right(let reply):
            desk.note = PuzzleWords.right
            if let position, let after = position.applying(move) {
                var before = BoardModel(position: after, orientation: orientation(for: run.puzzle), lastMove: move)
                before.checkSquare = Presenter.checkSquare(after)
                desk.arrival = PuzzleState.Arrival(before: before, move: reply.move)
            }
        case .solved:
            desk.note = nil
        case .wrong:
            desk.note = run.misses == 1 ? PuzzleWords.firstWrong : PuzzleWords.wrong
            desk.wrongMove = move
        case .ignored:
            break
        }
        desk.settle(run)
        recordLessonResult()
        refreshPuzzle(refused: step == .ignored)
    }

    /// Lifts the wrong move off the board, so the solver can try another.
    public func takeBackPuzzleMove() async {
        guard puzzles.wrongMove != nil else { return }
        puzzles.wrongMove = nil
        puzzles.note = nil
        refreshPuzzle()
    }

    /// Puts the line on the board and counts the puzzle as failed.
    public func showPuzzleAnswer() async {
        guard var run = puzzles.run, run.phase == .solving else { return }
        run.showAnswer()
        puzzles.run = run
        puzzles.note = nil
        puzzles.wrongMove = nil
        puzzles.arrival = nil
        puzzles.settle(run)
        recordLessonResult()
        refreshPuzzle()
    }

    /// Left and Right through the line, once the puzzle is over.
    func stepPuzzle(_ direction: StepDirection) async {
        if puzzles.lesson?.isConcept == true {
            switch direction {
            case .back: await conceptBack()
            case .forward: await advanceLesson()
            case .start, .end: break
            }
            return
        }
        guard let run = puzzles.run, run.phase != .solving else { return }
        let total = run.moves.count
        let ply = puzzles.viewPly ?? total
        let target: Int
        switch direction {
        case .back: target = max(0, ply - 1)
        case .forward: target = min(total, ply + 1)
        case .start: target = 0
        case .end: target = total
        }
        puzzles.viewPly = target == total ? nil : target
        puzzles.arrival = nil
        refreshPuzzle()
    }

    /// What a command may do while a puzzle is open, or nil for a command puzzles leave alone.
    func puzzleAvailability(_ id: CommandID) -> Bool? {
        switch id {
        case .nextPuzzle:
            guard let lesson = puzzles.lesson else { return true }
            if lesson.finished { return false }
            if lesson.isConcept || puzzles.run?.phase != .solving { return true }
            if case .placement = lesson.kind { return puzzles.wrongMove != nil }
            return false
        case .puzzleAnswer: return puzzles.state?.actions.contains(.answer) == true
        default: break
        }
        guard case .puzzle = surface, let state = puzzles.state else { return nil }
        if let lesson = puzzles.lesson, lesson.isConcept {
            switch id {
            case .flipBoard, .nextBoardTheme, .stepForward: return true
            case .stepBack: return lesson.at > 0
            case .stepToStart, .stepToEnd: return false
            default: return nil
            }
        }
        switch id {
        case .flipBoard, .nextBoardTheme: return true
        case .stepBack, .stepToStart: return state.isOver && state.ply > 0
        case .stepForward, .stepToEnd: return state.isOver && state.ply < state.plyCount
        default: return nil
        }
    }

    // The value the views draw

    /// Builds what the views draw.
    func refreshPuzzle(refused: Bool = false) {
        let desk = puzzles
        guard let run = desk.run, let last = run.positions.last else {
            desk.state = nil
            return
        }
        let puzzle = run.puzzle
        let total = run.moves.count
        let ply = min(desk.viewPly ?? total, total)
        let position = ply == total ? last : run.positions[ply]
        let isOver = run.phase != .solving
        var board = BoardModel(
            position: position, orientation: orientation(for: puzzle),
            lastMove: ply > 0 ? run.moves[ply - 1].move : nil, checkSquare: Presenter.checkSquare(position),
            movableSide: isOver || desk.wrongMove != nil ? nil : puzzle.solver)
        if !isOver, let wrong = desk.wrongMove { board.placedMove = wrong }
        board.isFinished = isOver
        board.viewingEarlier = ply < total
        if refused { board.sendState = .refused }

        var status: String
        var actions: [PuzzleAction]
        if let lesson = desk.lesson {
            (status, actions) = lessonStatus(lesson, run: run, ply: ply, total: total)
        } else {
        switch run.phase {
        case .solving:
            status = desk.note ?? PuzzleWords.find(puzzle.solver)
            actions = desk.wrongMove != nil ? [.takeBack, .answer] : [.answer]
        case .solved:
            let missed = run.firstResult == false ? PuzzleWords.countsAsMissed : nil
            let solved = [PuzzleWords.solved, missed, PuzzleWords.change(desk.rating, desk.change)].compactMap { $0 }
            status = ply < total ? MoveCount.text(ply: ply, total: total) + "." : solved.joined(separator: " ")
            actions = [.next]
        case .shown:
            let shown = [PuzzleWords.shown, PuzzleWords.change(desk.rating, desk.change), PuzzleWords.steps].compactMap { $0 }
            status = ply < total ? MoveCount.text(ply: ply, total: total) + "." : shown.joined(separator: " ")
            actions = [.next]
        }
        }
        desk.beat += 1
        let arrival = ply == total || desk.lesson?.isConcept == true ? desk.arrival : nil
        desk.arrival = nil
        func strip(_ side: Side) -> StripState {
            StripState(
                side: side, name: side == .white ? "White" : "Black", title: nil,
                rating: isOver && side != puzzle.solver && desk.lesson == nil ? puzzle.rating : nil, taken: [], lead: 0, clock: nil,
                isToMove: !isOver && position.sideToMove == side)
        }
        desk.state = PuzzleState(
            id: puzzle.id, board: board, arrival: arrival,
            top: strip(board.orientation.opposite), bottom: strip(board.orientation), statusLine: status,
            actions: actions,
            moves: Presenter.moveRows(start: puzzle.record.start, moves: run.moves.map(\.move), positions: run.positions),
            ply: ply, plyCount: total, isOver: isOver, beat: desk.beat)
    }
}
