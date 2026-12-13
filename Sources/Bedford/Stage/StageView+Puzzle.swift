import AppKit
import Board
import Rules

extension StageView {
    /// Draws the puzzle and returns whether the board shows. The opponent's move plays in on the board's own beat.
    func showPuzzle(_ puzzle: PuzzleState?) -> Bool {
        guard let puzzle else {
            leaveBoard()
            return false
        }
        let key = "puzzle." + puzzle.id + "#"
        let shown = key + String(puzzle.beat)
        let isNew = shownBoardID?.hasPrefix(key) != true
        topStrip.showsDetails = model.stripsShowDetails
        bottomStrip.showsDetails = model.stripsShowDetails
        topStrip.apply(puzzle.top, newGame: isNew)
        bottomStrip.apply(puzzle.bottom, newGame: isNew)
        coordinates.orientation = puzzle.board.orientation
        pendingAsk = nil
        if isNew {
            focusPending = true
            boardView.clearNotes()
        }
        if shownBoardID != shown {
            if let arrival = puzzle.arrival {
                boardView.setModel(arrival.before, animated: false)
                boardView.showUnseenMove(arrival.move, resulting: puzzle.board)
            } else {
                boardView.setModel(puzzle.board, animated: !isNew && !puzzle.board.viewingEarlier)
            }
        }
        shownBoardID = shown
        let actions = puzzle.actions.map {
            StatusLineView.Action(
                id: $0.id, title: $0.title,
                isPrimary: $0 == PuzzleAction.takeBack || $0 == LessonWords.next || $0.id == "lesson.nextup")
        }
        applyStatus(StatusLineView.Content(text: puzzle.statusLine, actions: actions), delay: 0)
        armClockTimer()
        return true
    }

    /// Takes a press on one of the puzzle's word buttons. Returns false for any other button.
    func puzzleStatusAction(_ id: String) -> Bool {
        switch id {
        case PuzzleAction.next.id: Task { await model.run(.nextPuzzle) }
        case PuzzleAction.answer.id: Task { await model.run(.puzzleAnswer) }
        case PuzzleAction.takeBack.id: Task { await model.takeBackPuzzleMove() }
        case LessonWords.hint.id: model.lessonHint()
        case LessonWords.back.id: Task { await model.conceptBack() }
        case LessonWords.next.id: Task { await model.advanceLesson() }
        case LessonWords.done.id: Task { await model.doneForToday() }
        case "lesson.nextup": Task { await model.nextUpStep() }
        default: return false
        }
        return true
    }
}
