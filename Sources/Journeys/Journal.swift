import Foundation
import Review

/// One step's record. Mastery is the approved rule: 4 of the last 5 on the first try, then one more
/// first-try solve on a later calendar day.
public struct StepProgress: Sendable, Hashable, Codable {
    public static let window = 5
    public static let needed = 4

    public private(set) var recent: [Bool] = []
    public private(set) var passedAt: Date?
    public private(set) var masteredAt: Date?

    public init() {}

    public var firstTries: Int { recent.filter { $0 }.count }
    public var isPassed: Bool { passedAt != nil }
    public var isMastered: Bool { masteredAt != nil }

    mutating func record(firstTry: Bool, now: Date, calendar: Calendar) {
        if let passedAt, masteredAt == nil, firstTry, !calendar.isDate(now, inSameDayAs: passedAt), now > passedAt {
            masteredAt = now
        }
        recent.append(firstTry)
        if recent.count > Self.window { recent.removeFirst() }
        if passedAt == nil, firstTries >= Self.needed { passedAt = now }
    }
}

/// Everything Journeys remembers about the player: the journeys underway, each step's record,
/// the skill tracker, the shared review queue and its daily cap.
public struct Journal: Sendable, Hashable, Codable {
    public static let maxActive = ReviewQueue.maxActiveJourneys

    public private(set) var active: [String] = []
    public private(set) var steps: [String: StepProgress] = [:]
    public private(set) var seen: Set<String> = []
    public private(set) var tracker = SkillTracker()
    public private(set) var queue = ReviewQueue()
    public var cap = DailyCap()
    public private(set) var controls: [String: DifficultyControl] = [:]
    public private(set) var reviewDay: Date?
    public private(set) var reviewsDone = 0
    /// The player's answer on the level screen, nil until they give one.
    public private(set) var level: Level?
    /// Where placement started each journey. Steps before it are passed over, not mastered.
    public private(set) var placed: [String: Int] = [:]
    /// Forks found in the player's finished games, oldest first, and the games already read for them.
    public private(set) var ownForks: [MissedFork] = []
    public private(set) var scannedGames: Set<String> = []
    /// The Lichess account the forks came from. Another account starts the list again.
    public private(set) var ownAccount: String?
    /// How many goals and own forks each step has served, so a step that has shown every start keeps turning.
    public private(set) var plays: [String: Int] = [:]

    public init() {}

    enum CodingKeys: String, CodingKey {
        case active, steps, seen, tracker, queue, cap, controls, reviewDay, reviewsDone, level, placed, ownForks, scannedGames, ownAccount, plays
    }

    /// Reads a journal saved by any earlier build: a field it did not have yet takes its starting value.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try c.decodeIfPresent([String].self, forKey: .active) ?? []
        steps = try c.decodeIfPresent([String: StepProgress].self, forKey: .steps) ?? [:]
        seen = try c.decodeIfPresent(Set<String>.self, forKey: .seen) ?? []
        tracker = try c.decodeIfPresent(SkillTracker.self, forKey: .tracker) ?? SkillTracker()
        queue = try c.decodeIfPresent(ReviewQueue.self, forKey: .queue) ?? ReviewQueue()
        cap = try c.decodeIfPresent(DailyCap.self, forKey: .cap) ?? DailyCap()
        controls = try c.decodeIfPresent([String: DifficultyControl].self, forKey: .controls) ?? [:]
        reviewDay = try c.decodeIfPresent(Date.self, forKey: .reviewDay)
        reviewsDone = try c.decodeIfPresent(Int.self, forKey: .reviewsDone) ?? 0
        level = try c.decodeIfPresent(Level.self, forKey: .level)
        placed = try c.decodeIfPresent([String: Int].self, forKey: .placed) ?? [:]
        ownForks = try c.decodeIfPresent([MissedFork].self, forKey: .ownForks) ?? []
        scannedGames = try c.decodeIfPresent(Set<String>.self, forKey: .scannedGames) ?? []
        ownAccount = try c.decodeIfPresent(String.self, forKey: .ownAccount)
        plays = try c.decodeIfPresent([String: Int].self, forKey: .plays) ?? [:]
    }

    /// Keeps what a scan of finished games found. A game is read once.
    public mutating func addScanned(games: [String], found: [MissedFork], account: String? = nil) {
        if let account = account?.lowercased(), account != ownAccount {
            ownForks = []
            scannedGames = []
            ownAccount = account
        }
        scannedGames.formUnion(games)
        for fork in found where !ownForks.contains(where: { $0.id == fork.id }) { ownForks.append(fork) }
    }

    /// The next fork from the player's own games: unseen first, then round again, passing over any held back.
    public func nextOwnFork(holding held: Set<String> = []) -> MissedFork? {
        let open = ownForks.filter { !held.contains($0.id) }
        guard !open.isEmpty else { return nil }
        return open.first { !seen.contains($0.id) } ?? open[(plays["own"] ?? 0) % open.count]
    }

    /// One fork from the player's games played. It counts toward its step as a drill puzzle does.
    public mutating func recordOwn(_ id: String, step: Step, in journey: Journey, firstTry: Bool, now: Date, calendar: Calendar = .current) {
        seen.insert(id)
        plays["own", default: 0] += 1
        let key = Self.key(journey.id, step.id)
        var record = steps[key] ?? StepProgress()
        record.record(firstTry: firstTry, now: now, calendar: calendar)
        steps[key] = record
    }

    /// Keeps the level, where each journey begins and the daily review time, and makes the picked journeys the ones
    /// underway. Run again after a change of level, it replaces the journeys underway; their progress stays.
    public mutating func setOff(level: Level, joins: [String: Int], picks: [Journey], minutes: Int) {
        self.level = level
        placed = joins
        cap = DailyCap(minutes: minutes)
        active = []
        for journey in picks { start(journey) }
    }

    /// One placement puzzle. It moves the theme estimate at full weight, as an unlabeled puzzle would, and nothing else.
    public mutating func recordPlacement(_ puzzle: Puzzle, theme: String, won: Bool, global: PuzzleRating) {
        seen.insert(puzzle.id)
        tracker.record(
            puzzleThemes: puzzle.themes, servedAs: StepWeight.mix, puzzleRating: Double(puzzle.rating),
            puzzleDeviation: Double(puzzle.deviation), won: won, global: global)
    }

    static func key(_ journey: String, _ step: String) -> String { journey + "/" + step }

    public func progress(_ step: Step, in journey: Journey) -> StepProgress {
        steps[Self.key(journey.id, step.id)] ?? StepProgress()
    }

    /// The first step not yet mastered, or the step count when every step is.
    public func current(_ journey: Journey) -> Int {
        let from = min(placed[journey.id] ?? 0, journey.steps.count)
        return journey.steps.indices.first { i in
            let step = journey.steps[i]
            guard i >= from, !progress(step, in: journey).isMastered else { return false }
            return !step.ownGames || !ownForks.isEmpty
        } ?? journey.steps.count
    }

    public func mastered(_ journey: Journey) -> Int {
        journey.steps.filter { progress($0, in: journey).isMastered }.count
    }

    public func isActive(_ journey: Journey) -> Bool { active.contains(journey.id) }

    /// Adds a journey to the ones underway. Refused when three are already running.
    @discardableResult
    public mutating func start(_ journey: Journey) -> Bool {
        if active.contains(journey.id) { return true }
        guard active.count < Self.maxActive else { return false }
        active.append(journey.id)
        return true
    }

    public mutating func stop(_ journey: Journey) {
        active.removeAll { $0 == journey.id }
    }

    /// The next unseen puzzle for a step's drill, served under the step's themes in turn, at the
    /// player's strength in that theme minus the journey's difficulty offset.
    public func nextPuzzle(
        for step: Step, in journey: Journey, entries: [PuzzleSet.Entry], global: PuzzleRating, easier: Double = 0
    ) -> PuzzleSet.Entry? {
        let attempts = progress(step, in: journey).recent.count + seen.count
        guard let theme = PracticePicker.theme(forStep: attempts, of: step.themes) else { return nil }
        let control = controls[journey.id] ?? DifficultyControl()
        let target = PracticePicker.target(theme: theme, tracker: tracker, global: global, control: control) - easier
        return PracticePicker(entries: entries).next(theme: theme, target: target, seen: seen)
            ?? entries.first { !seen.contains($0.id) }
    }

    /// One drill or mix puzzle finished. Only these parts count toward mastery. A puzzle missed or
    /// solved with help goes into review; the puzzle that masters a step stays in review as its sample.
    public mutating func recordDrill(
        _ puzzle: Puzzle, servedAs theme: String, step: Step, in journey: Journey, grade: Grade,
        global: PuzzleRating, now: Date, calendar: Calendar = .current
    ) {
        let firstTry = grade == .good
        seen.insert(puzzle.id)
        let key = Self.key(journey.id, step.id)
        var record = steps[key] ?? StepProgress()
        let wasMastered = record.isMastered
        record.record(firstTry: firstTry, now: now, calendar: calendar)
        steps[key] = record
        tracker.record(
            puzzleThemes: puzzle.themes, servedAs: theme, puzzleRating: Double(puzzle.rating),
            puzzleDeviation: Double(puzzle.deviation), won: firstTry, global: global)
        var control = controls[journey.id] ?? DifficultyControl()
        control.record(firstTryWon: firstTry)
        controls[journey.id] = control
        if grade != .good || (record.isMastered && !wasMastered) {
            queue.add(id: puzzle.id, journey: journey.id, theme: theme, now: now)
        }
    }

    /// The goal start to play next: the first not yet played, then round again.
    public func nextGoal(for step: Step, in journey: Journey) -> Int? {
        guard let goal = step.goal, !goal.starts.isEmpty else { return nil }
        let ids = goal.starts.indices.map { Self.goalID(step, $0) }
        return ids.firstIndex { !seen.contains($0) } ?? (plays[Self.key(journey.id, step.id)] ?? 0) % ids.count
    }

    public static func goalID(_ step: Step, _ index: Int) -> String { "goal-\(step.id)-\(index)" }

    /// One goal played out. It counts toward the step as a drill puzzle does, and touches no puzzle estimate.
    public mutating func recordGoal(_ index: Int, step: Step, in journey: Journey, firstTry: Bool, now: Date, calendar: Calendar = .current) {
        seen.insert(Self.goalID(step, index))
        let key = Self.key(journey.id, step.id)
        plays[key, default: 0] += 1
        var record = steps[key] ?? StepProgress()
        record.record(firstTry: firstTry, now: now, calendar: calendar)
        steps[key] = record
    }

    /// A guided puzzle finished. It counts toward nothing, but a miss or a hint still sends it to review.
    public mutating func recordGuided(_ puzzle: Puzzle, servedAs theme: String, in journey: Journey, grade: Grade, now: Date) {
        seen.insert(puzzle.id)
        if grade != .good { queue.add(id: puzzle.id, journey: journey.id, theme: theme, now: now) }
    }

    /// Today's review, the most overdue first, inside what is left of the daily cap.
    public func todaysReview(now: Date, calendar: Calendar = .current) -> [ReviewItem] {
        queue.today(now: now, cap: cap, doneToday: doneToday(now: now, calendar: calendar))
    }

    public mutating func recordReview(_ id: String, _ grade: Grade, now: Date, calendar: Calendar = .current) {
        if let day = reviewDay, calendar.isDate(day, inSameDayAs: now) {
            reviewsDone += 1
        } else {
            reviewDay = now
            reviewsDone = 1
        }
        queue.grade(id, grade, now: now)
    }

    func doneToday(now: Date, calendar: Calendar) -> Int {
        guard let day = reviewDay, calendar.isDate(day, inSameDayAs: now) else { return 0 }
        return reviewsDone
    }
}
