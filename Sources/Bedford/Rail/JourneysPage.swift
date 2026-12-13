import Foundation
import Journeys
import Review
import Rules

/// The Journeys page as overview tiles: today's review, the journeys underway and the rest, or one journey's steps.
@MainActor
extension RailBuilder {
    static func journeysPage(_ model: AppModel) -> OverviewContent {
        let desk = model.journeys
        let journal = desk.journal
        var groups: [(OverviewGroup, [RailItem])] = []
        func add(_ title: String, _ items: [RailItem], count: Int? = nil, hint: String? = nil) {
            guard !items.isEmpty else { return }
            groups.append((OverviewGroup(title: title, count: items.count, hint: hint, figure: count.map(String.init)), items))
        }
        if let id = desk.focus, let journey = JourneyDesk.journey(id) {
            let current = journal.current(journey)
            let steps = journey.steps.enumerated().map { index, step in
                let mastered = journal.progress(step, in: journey).isMastered
                let puzzle = desk.tilePuzzle(step, in: journey)
                var item = tile(
                    id: "step:\(id):\(index)", title: step.name, caption: mastered ? "Mastered" : nil,
                    opens: puzzle == nil ? .none : .journeyStep, puzzle: puzzle, active: index == current, model: model)
                item.isFinished = puzzle == nil
                return item
            }
            add("Steps", steps, hint: LessonWords.jump)
        } else {
            let due = journal.todaysReview(now: .now)
            if let first = due.first {
                add(LessonWords.review, [tile(
                    id: "review", title: "Review", caption: LessonWords.reviewCaption(due.count), opens: .journeyReview,
                    puzzle: try? desk.puzzleSet()?.puzzle(id: first.id), active: false, model: model)], count: due.count)
            }
            func journeyTile(_ journey: Journey) -> RailItem {
                let current = journal.current(journey)
                let caption: String
                if journal.queue.isKept(journey: journey.id) {
                    caption = "Kept"
                } else if current == journey.steps.count {
                    caption = "Mastered"
                } else if journal.isActive(journey) {
                    caption = "Step \(current + 1) of \(journey.steps.count)"
                } else {
                    caption = "\(journey.steps.count) steps"
                }
                let from = min(current, journey.steps.count - 1)
                let puzzle = (journey.steps[from...] + journey.steps[..<from]).lazy.compactMap { desk.tilePuzzle($0, in: journey) }.first
                return tile(
                    id: "journey:" + journey.id, title: journey.name, caption: caption, opens: .journey,
                    puzzle: puzzle, active: false, model: model)
            }
            let underway = desk.underway
            add(LessonWords.underway, underway.map(journeyTile))
            add(LessonWords.all, Catalog.all.filter { !underway.contains($0) }.map(journeyTile))
        }
        return .tiles(groups.flatMap(\.1), watch: false, groups: groups.map(\.0))
    }

    private static func tile(
        id: String, title: String, caption: String?, opens: RailOpens, puzzle: Puzzle?, active: Bool, model: AppModel
    ) -> RailItem {
        let record = puzzle?.record
        var item = RailItem(
            id: id, kind: .finished, mark: nil, title: title, number: nil, secondLine: caption ?? "", timeLeft: caption,
            isActive: active, isDimmed: false, isFinished: false, opens: opens,
            speech: [title, caption].compactMap { $0 }.joined(separator: ", "),
            position: record.map { $0.positions[1] }, lastMove: record?.moves[0].move, side: puzzle?.solver ?? .white)
        item.theme = model.boardTheme(for: "journeys")
        return item
    }
}

extension JourneyDesk {
    /// The position a step's tile shows: its first concept position, or the first puzzle carrying its theme.
    func tilePuzzle(_ step: Step, in journey: Journey) -> Puzzle? {
        guard let set = puzzleSet() else { return nil }
        if let id = step.concept.first { return try? set.puzzle(id: id) }
        guard !step.themes.isEmpty, let entry = set.entries.first(where: { $0.themeList.contains(where: step.themes.contains) }) else { return nil }
        return try? set.puzzle(entry)
    }
}

extension AppModel {
    /// The header's line beside the title on the Journeys page.
    var journeysMeta: String? {
        guard surface == .overview, railView == .journeys else { return nil }
        guard let id = journeys.focus, let journey = JourneyDesk.journey(id) else { return LessonWords.allLine }
        return journey.line
    }
}
