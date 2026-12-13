import Board
import Foundation
import Journeys
import Review
import Rules

extension AppModel {
    // The page

    /// Shows the Journeys page: every journey, or one journey's steps.
    public func showJourneys(focus: String? = nil) async {
        journeys.focus = focus
        railView = .journeys
        if surface != .overview { await openOverview() }
        if journeys.needsOpening, focus == nil { viewRequest = .journeysOpening }
    }

    // The opening: level, placement, the first three

    /// Asks the level question again, starting from the answers already given.
    func changeJourneysLevel() async {
        let journal = journeys.journal
        var draft = OpeningDraft()
        if let level = journal.level { draft.choose(level) }
        if journal.active.count == 3 { draft.picks = journal.active }
        draft.minutes = journal.cap.minutes
        journeys.draft = draft
        journeys.opening = .level
        await showJourneys()
        viewRequest = .journeysOpening
    }

    func chooseLevel(_ level: Level) {
        journeys.draft.choose(level)
    }

    func confirmLevel() {
        guard journeys.draft.level != nil else { return }
        journeys.opening = .placement
    }

    func skipPlacement() {
        guard let level = journeys.draft.level else { return }
        journeys.draft.joins = Placement.trusted(level)
        journeys.opening = .firstThree
    }

    /// The ten placement puzzles run on the puzzle board, one after another, with no hints.
    func startPlacement() async {
        guard let level = journeys.draft.level, let set = journeys.puzzleSet() else { return }
        let target = journeys.placementTarget
        let mine = openGeneration
        let probes = await Task.detached(priority: .userInitiated) { Placement.probes(level: level, set: set, target: target) }.value
        guard mine == openGeneration else { return }
        var lesson = Lesson(kind: .placement)
        lesson.probes = probes
        await openProbe(lesson)
    }

    private func openProbe(_ lesson: Lesson) async {
        var lesson = lesson
        while lesson.at < lesson.probes.count {
            let probe = lesson.probes[lesson.at]
            if let puzzle = try? journeys.puzzleSet()?.puzzle(id: probe.puzzle) {
                lesson.theme = probe.theme
                lesson.recorded = false
                _ = await openPuzzle(puzzle, lesson: lesson)
                return
            }
            lesson.at += 1
        }
        journeys.draft.joins = Placement.joins(results: lesson.results)
        journeys.opening = .firstThree
        await showJourneys()
        viewRequest = .journeysOpening
    }

    func setOffJourneys() async {
        let draft = journeys.draft
        guard let level = draft.level else { return }
        journeys.update {
            $0.setOff(level: level, joins: draft.joins, picks: draft.picks.compactMap(JourneyDesk.journey), minutes: draft.minutes)
        }
        journeys.draft = OpeningDraft()
        journeys.opening = .level
        await showJourneys()
    }

    // A step

    /// Opens a step. A returning player skips the concept and guided parts and goes straight to the counted ones.
    public func openStep(journey id: String, index: Int) async {
        guard let journey = JourneyDesk.journey(id), journey.steps.indices.contains(index) else { return }
        let step = journey.steps[index]
        let desk = journeys
        desk.update { $0.start(journey) }
        let set = desk.puzzleSet()
        var lesson = Lesson(kind: .step(journey: id, index: index))
        lesson.concepts = step.concept.compactMap { try? set?.puzzle(id: $0) }
        var parts = step.parts.filter { [.concept, .guided, .drill, .stretch, .mix].contains($0) || ($0 == .goal && step.goal != nil) }
        if lesson.concepts.isEmpty { parts.removeAll { $0 == .concept } }
        if !desk.journal.progress(step, in: journey).recent.isEmpty,
            let first = parts.firstIndex(where: { $0 == .drill || $0 == .mix || $0 == .goal }) {
            parts = Array(parts[first...])
        }
        lesson.parts = parts
        await openLessonPart(lesson)
    }

    private func openLessonPart(_ lesson: Lesson) async {
        var lesson = lesson
        guard let part = lesson.currentPart else {
            await finishLesson(lesson)
            return
        }
        if part == .concept {
            await openConcept(lesson)
            return
        }
        guard case .step(let id, let index) = lesson.kind, let journey = JourneyDesk.journey(id) else { return }
        let step = journey.steps[index]
        let desk = journeys
        if part == .goal {
            await openGoal(lesson, step: step, in: journey)
            return
        }
        if step.ownGames {
            await openOwnFork(lesson, step: step, in: journey)
            return
        }
        lesson.goal = nil
        lesson.own = nil
        let mine = openGeneration
        let pool = await desk.entries(for: step, in: journey)
        guard mine == openGeneration else { return }
        guard let set = desk.puzzleSet(),
            let entry = desk.journal.nextPuzzle(
                for: step, in: journey, entries: pool, global: puzzles.rating, easier: Lesson.easier(part)),
            let puzzle = try? set.puzzle(entry)
        else {
            lesson.part += 1
            lesson.at = 0
            await openLessonPart(lesson)
            return
        }
        lesson.theme = step.themes.first { entry.themeList.contains($0) } ?? step.themes.first ?? ""
        lesson.rung = nil
        lesson.hint = nil
        lesson.recorded = false
        _ = await openPuzzle(puzzle, lesson: lesson)
    }

    /// A goal start, played against the tables.
    private func openGoal(_ lesson: Lesson, step: Step, in journey: Journey) async {
        var lesson = lesson
        guard let goal = step.goal, let index = journeys.journal.nextGoal(for: step, in: journey),
            let puzzle = goal.puzzle(index, id: Journal.goalID(step, index))
        else {
            lesson.part += 1
            lesson.at = 0
            await openLessonPart(lesson)
            return
        }
        lesson.goal = index
        lesson.own = nil
        lesson.theme = ""
        lesson.rung = nil
        lesson.hint = nil
        lesson.recorded = false
        _ = await openPuzzle(puzzle, lesson: lesson, oracle: GoalOracle(goal))
    }

    /// A fork from the player's own finished games. New games are read first, and a fork within two moves of a game
    /// in progress is held back until that game moves on.
    private func openOwnFork(_ lesson: Lesson, step: Step, in journey: Journey) async {
        var lesson = lesson
        let mine = openGeneration
        if lesson.at == 0 {
            // With forks already kept, the new games are read behind the lesson, not before it.
            if journeys.journal.ownForks.isEmpty { await scanOwnGames() } else { Task { [weak self] in await self?.scanOwnGames() } }
        }
        let journal = journeys.journal
        let held: Set<String>
        if let placements = inProgressPlacements {
            let forks = journal.ownForks
            held = await Task.detached(priority: .userInitiated) { ForkFinder.held(forks, near: placements) }.value
        } else {
            held = Set(journal.ownForks.map(\.id))
        }
        guard mine == openGeneration else { return }
        let open = journal.ownForks.count - held.count
        guard lesson.at < open, let fork = journal.nextOwnFork(holding: held), let puzzle = fork.puzzle() else {
            lesson.part += 1
            lesson.at = 0
            await openLessonPart(lesson)
            return
        }
        lesson.own = fork.id
        lesson.goal = nil
        lesson.theme = "fork"
        lesson.rung = nil
        lesson.hint = nil
        lesson.recorded = false
        _ = await openPuzzle(puzzle, lesson: lesson)
    }

    func scanOwnGames() async {
        guard canRead, !username.isEmpty, let games = try? await client.finishedGames(max: 30) else { return }
        await journeys.scan(games, me: username)
    }

    /// The boards of games in progress, or nil when the list cannot vouch for every one of them, so every fork waits.
    private var inProgressPlacements: [String]? {
        guard isSignedIn, !listStatus.isStale(at: clock.now()), listStatus.unreadable == 0, !listStatus.isTruncated else { return nil }
        let games = list.rows.filter { $0.kind == .game && !$0.isEnded }
        let placements = games.compactMap { $0.position?.fen.split(separator: " ").first.map(String.init) }
        return placements.count == games.count ? placements : nil
    }

    private func lessonGoal(_ lesson: Lesson) -> Goal? {
        guard lesson.goal != nil, case .step(let id, let index) = lesson.kind else { return nil }
        return JourneyDesk.journey(id)?.steps[index].goal
    }

    /// A concept position: the board shows the key move playing in, and the words say what it does.
    private func openConcept(_ lesson: Lesson) async {
        if asksBeforeLeaving({ [self] in await openConcept(lesson) }) { return }
        let puzzle = lesson.concepts[lesson.at]
        _ = await openPuzzle(puzzle, lesson: lesson)
        guard var run = puzzles.run else { return }
        run.showAnswer()
        puzzles.run = run
        let record = puzzle.record
        if record.moves.count > 2 { puzzles.viewPly = 2 }
        var before = BoardModel(
            position: record.positions[1], orientation: flipped ? puzzle.solver.opposite : puzzle.solver,
            lastMove: record.moves[0].move)
        before.checkSquare = Presenter.checkSquare(record.positions[1])
        puzzles.arrival = PuzzleState.Arrival(before: before, move: record.moves[1].move)
        refreshPuzzle()
    }

    private func finishLesson(_ lesson: Lesson) async {
        guard case .step = lesson.kind, lesson.counted > 0 else {
            await showJourneys(focus: lessonJourney(lesson))
            return
        }
        var lesson = lesson
        lesson.finished = true
        puzzles.lesson = lesson
        refreshPuzzle()
    }

    private func lessonJourney(_ lesson: Lesson) -> String? {
        if case .step(let id, _) = lesson.kind { return id }
        return nil
    }

    // Review

    public func openReview() async {
        let due = journeys.journal.todaysReview(now: .now)
        guard !due.isEmpty else { return }
        var lesson = Lesson(kind: .review)
        lesson.items = due
        await openReviewItem(lesson)
    }

    private func openReviewItem(_ lesson: Lesson) async {
        var lesson = lesson
        while lesson.at < lesson.items.count {
            let item = lesson.items[lesson.at]
            if let puzzle = try? journeys.puzzleSet()?.puzzle(id: item.id) {
                lesson.theme = item.theme
                lesson.rung = nil
                lesson.hint = nil
                lesson.recorded = false
                _ = await openPuzzle(puzzle, lesson: lesson)
                return
            }
            lesson.at += 1
        }
        await showJourneys()
    }

    // Moving through

    /// Next: the next concept, puzzle, part or review item.
    func advanceLesson() async {
        guard var lesson = puzzles.lesson else { return }
        if lesson.finished { return }
        if case .review = lesson.kind {
            lesson.at += 1
            await openReviewItem(lesson)
            return
        }
        if case .placement = lesson.kind {
            lesson.at += 1
            await openProbe(lesson)
            return
        }
        guard let part = lesson.currentPart else { return }
        let size = part == .concept ? lesson.concepts.count : Lesson.size(of: part)
        if lesson.at + 1 < size {
            lesson.at += 1
        } else {
            lesson.part += 1
            lesson.at = 0
        }
        await openLessonPart(lesson)
    }

    func conceptBack() async {
        guard var lesson = puzzles.lesson, lesson.isConcept, lesson.at > 0 else { return }
        lesson.at -= 1
        await openConcept(lesson)
    }

    func nextUpStep() async {
        guard let lesson = puzzles.lesson, case .step(let id, let index) = lesson.kind else { return }
        await openStep(journey: id, index: index + 1)
    }

    func doneForToday() async {
        let focus = puzzles.lesson.flatMap(lessonJourney)
        await showJourneys(focus: focus)
    }

    /// Climbs one hint rung, passing over a rung with nothing to say here.
    func lessonHint() {
        guard var lesson = puzzles.lesson, lesson.goal == nil, let run = puzzles.run, run.phase == .solving else { return }
        var next = lesson.rung.map { Rung(rawValue: $0.rawValue + 1) } ?? .look
        while let rung = next {
            if let words = HintWords.line(rung, puzzle: run.puzzle, ply: run.moves.count, theme: lesson.theme) {
                lesson.rung = rung
                lesson.hint = words
                puzzles.lesson = lesson
                refreshPuzzle()
                return
            }
            next = Rung(rawValue: rung.rawValue + 1)
        }
    }

    /// Once a lesson puzzle is over, its grade goes into the journal, once.
    func recordLessonResult() {
        guard var lesson = puzzles.lesson, !lesson.recorded, !lesson.isConcept, let run = puzzles.run else { return }
        if case .placement = lesson.kind {
            guard run.phase != .solving || puzzles.wrongMove != nil, lesson.probes.indices.contains(lesson.at) else { return }
            let won = run.phase == .solved && run.misses == 0
            lesson.recorded = true
            lesson.results[lesson.probes[lesson.at]] = won
            let puzzle = run.puzzle, theme = lesson.theme, global = puzzles.rating
            journeys.update { $0.recordPlacement(puzzle, theme: theme, won: won, global: global) }
            puzzles.lesson = lesson
            return
        }
        guard run.phase != .solving else { return }
        lesson.recorded = true
        lesson.hint = nil
        let grade: Grade
        if run.phase == .shown || (lesson.rung.map { $0 >= Rung.answer } ?? false) {
            grade = .again
        } else if run.misses > 0 || lesson.rung != nil {
            grade = .hard
        } else {
            grade = .good
        }
        let puzzle = run.puzzle, theme = lesson.theme
        switch lesson.kind {
        case .placement:
            break
        case .review:
            journeys.update { $0.recordReview(puzzle.id, grade, now: .now) }
        case .step(let id, let index):
            guard let journey = JourneyDesk.journey(id) else { break }
            let step = journey.steps[index]
            let global = puzzles.rating
            if let own = lesson.own {
                journeys.update { $0.recordOwn(own, step: step, in: journey, firstTry: grade == .good, now: .now) }
                lesson.counted += 1
                if grade == .good { lesson.clean += 1 }
            } else if lesson.currentPart == .goal, let goal = lesson.goal {
                journeys.update { $0.recordGoal(goal, step: step, in: journey, firstTry: grade == .good, now: .now) }
                lesson.counted += 1
                if grade == .good { lesson.clean += 1 }
            } else if lesson.currentPart == .drill || lesson.currentPart == .mix {
                journeys.update {
                    $0.recordDrill(puzzle, servedAs: theme, step: step, in: journey, grade: grade, global: global, now: .now)
                }
                lesson.counted += 1
                if grade == .good { lesson.clean += 1 }
            } else {
                journeys.update { $0.recordGuided(puzzle, servedAs: theme, in: journey, grade: grade, now: .now) }
            }
        }
        puzzles.lesson = lesson
    }

    // The words

    /// The status line and its buttons while a lesson holds the board.
    func lessonStatus(_ lesson: Lesson, run: PuzzleRun, ply: Int, total: Int) -> (String, [PuzzleAction]) {
        let puzzle = run.puzzle
        if case .placement = lesson.kind {
            if puzzles.wrongMove != nil { return (PuzzleWords.wrongPlain, [LessonWords.next]) }
            switch run.phase {
            case .solving: return (puzzles.note ?? HintWords.mission(puzzle), [])
            case .solved: return (PuzzleWords.solved, [LessonWords.next])
            case .shown: return (PuzzleWords.solved, [LessonWords.next])
            }
        }
        if lesson.isConcept {
            let words = [HintWords.reason(puzzle: puzzle, ply: 1), HintWords.reason(puzzle: puzzle, ply: 3)].compactMap { $0 }
            return (words.joined(separator: " "), lesson.at > 0 ? [LessonWords.back, LessonWords.next] : [LessonWords.next])
        }
        if lesson.finished, case .step(let id, let index) = lesson.kind, let journey = JourneyDesk.journey(id) {
            let progress = journeys.journal.progress(journey.steps[index], in: journey)
            let words = LessonWords.tally(
                clean: lesson.clean, counted: lesson.counted, passed: progress.isPassed && !progress.isMastered)
            var actions: [PuzzleAction] = []
            if index + 1 < journey.steps.count { actions.append(LessonWords.nextUp(journey.steps[index + 1].name)) }
            actions.append(LessonWords.done)
            return (words, actions)
        }
        switch run.phase {
        case .solving:
            let goal = lessonGoal(lesson)
            let status = lesson.hint ?? puzzles.note ?? goal?.mission(puzzle.solver) ?? HintWords.mission(puzzle)
            if puzzles.wrongMove != nil { return (status, [.takeBack, .answer]) }
            return (status, lesson.rung == .line || goal != nil ? [.answer] : [LessonWords.hint, .answer])
        case .solved:
            let missed = run.firstResult == false ? PuzzleWords.countsAsMissed : nil
            let words = [PuzzleWords.solved, missed].compactMap { $0 }.joined(separator: " ")
            return (ply < total ? MoveCount.text(ply: ply, total: total) + "." : words, [.next])
        case .shown:
            let words = PuzzleWords.shown + " " + PuzzleWords.steps
            return (ply < total ? MoveCount.text(ply: ply, total: total) + "." : words, [.next])
        }
    }

    /// The page header over a lesson: the step's name, then where it stands.
    var lessonTitle: String? {
        guard case .puzzle = surface, let lesson = puzzles.lesson else { return nil }
        switch lesson.kind {
        case .review: return "Review"
        case .placement: return OpeningWords.placementTitle
        case .step(let id, let index): return JourneyDesk.journey(id)?.steps[index].name
        }
    }

    var lessonMeta: String? {
        guard case .puzzle = surface, let lesson = puzzles.lesson, !lesson.finished else { return nil }
        switch lesson.kind {
        case .review:
            return "\(lesson.at + 1) of \(lesson.items.count)"
        case .placement:
            return "\(lesson.at + 1) of \(lesson.probes.count)"
        case .step(let id, let index):
            guard let journey = JourneyDesk.journey(id), let part = lesson.currentPart else { return nil }
            let where_ = "step \(index + 1) of \(journey.steps.count)"
            if part == .concept { return where_ + " · concept \(lesson.at + 1) of \(lesson.concepts.count)" }
            return where_ + " · \(lesson.at + 1) of \(Lesson.size(of: part))"
        }
    }
}
