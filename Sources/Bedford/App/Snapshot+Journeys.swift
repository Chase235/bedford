import Foundation
import Journeys
import Lichess
import Review

extension Snapshot {
    /// Three journeys underway, two fork steps mastered, and a few positions due for review.
    static func seedJourneys(_ model: AppModel) async {
        let desk = model.journeys
        let twoDaysAgo = Date.now - 2 * 86_400, yesterday = Date.now - 86_400
        let global = model.puzzles.rating
        func drill(_ journey: Journey, _ index: Int, _ grades: [Grade], at day: Date) async {
            let step = journey.steps[index]
            let pool = await desk.entries(for: step, in: journey)
            for grade in grades {
                guard let entry = desk.journal.nextPuzzle(for: step, in: journey, entries: pool, global: global),
                    let puzzle = try? desk.puzzleSet()?.puzzle(entry)
                else { return }
                desk.update {
                    $0.recordDrill(puzzle, servedAs: step.themes[0], step: step, in: journey, grade: grade, global: global, now: day)
                }
            }
        }
        desk.update { journal in
            for journey in [Catalog.forks, Catalog.moveSafety, Catalog.rookEndings] { journal.start(journey) }
        }
        await drill(Catalog.forks, 0, [.good, .good, .good, .good], at: twoDaysAgo)
        await drill(Catalog.forks, 0, [.good], at: yesterday)
        await drill(Catalog.forks, 1, [.good, .good, .hard, .good, .good], at: twoDaysAgo)
        await drill(Catalog.forks, 1, [.good], at: yesterday)
        await drill(Catalog.forks, 2, [.good, .again], at: yesterday)
        await drill(Catalog.moveSafety, 0, [.good, .good, .good, .good, .again, .hard], at: twoDaysAgo)
        await drill(Catalog.rookEndings, 0, [.again], at: twoDaysAgo)
    }

    static func arrangeJourneys(_ state: String, _ model: AppModel) async -> Bool {
        if let opening = await arrangeOpening(state, model) { return opening }
        await seedJourneys(model)
        switch state {
        case "journeys":
            await model.showJourneys()
        case "journeys-forks":
            await model.showJourneys(focus: "forks")
        case "journeys-concept":
            await model.openStep(journey: "forks", index: 3)
        case "journeys-drill":
            await model.openStep(journey: "forks", index: 2)
        case "journeys-hint":
            await model.openStep(journey: "forks", index: 2)
            model.lessonHint()
            model.lessonHint()
        case "journeys-done":
            await model.openStep(journey: "forks", index: 2)
            guard var lesson = model.puzzles.lesson else { return false }
            lesson.finished = true
            lesson.counted = 5
            lesson.clean = 4
            model.puzzles.lesson = lesson
            model.refreshPuzzle()
        case "journeys-review":
            await model.openReview()
        case "journeys-own":
            guard let set = model.journeys.puzzleSet() else { return false }
            let found = Catalog.forks.steps[0].concept.compactMap { try? set.puzzle(id: $0) }.flatMap { puzzle -> [MissedFork] in
                let facing = puzzle.record.positions[1]
                guard let other = facing.legalMoves().first(where: { $0 != puzzle.record.moves[1].move && facing.capturedSquare(for: $0) == nil })
                else { return [] }
                return ForkFinder.missed(
                    game: puzzle.id, sans: [puzzle.record.moves[0].san, facing.san(for: other)], player: puzzle.solver,
                    from: puzzle.record.start)
            }
            model.journeys.update { $0.addScanned(games: [], found: found) }
            let own = Catalog.forks.steps.firstIndex { $0.ownGames } ?? 0
            await model.openStep(journey: "forks", index: own)
        case "journeys-goal":
            await model.openStep(journey: "rook-endings", index: 1)
        default:
            return false
        }
        return model.surface == .overview || model.puzzles.state != nil
    }

    /// The opening card's three pages and a placement puzzle, from a fresh journal.
    private static func arrangeOpening(_ state: String, _ model: AppModel) async -> Bool? {
        let desk = model.journeys
        switch state {
        case "journeys-level":
            desk.draft.choose(.club)
        case "journeys-placement":
            desk.lichessPuzzles = try? JSONDecoder().decode(PerfStat.self, from: Data(#"{"games":412,"rating":1720}"#.utf8))
            desk.draft.choose(.club)
            desk.opening = .placement
        case "journeys-three":
            desk.draft.choose(.club)
            desk.draft.joins = Placement.trusted(.club)
            desk.opening = .firstThree
        case "journeys-probe":
            desk.draft.choose(.club)
            await model.startPlacement()
            return model.puzzles.state != nil
        default:
            return nil
        }
        await model.showJourneys()
        return true
    }
}
