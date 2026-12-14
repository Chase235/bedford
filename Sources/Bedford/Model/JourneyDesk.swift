import Foundation
import Journeys
import Lichess
import Observation
import Review
import Rules

/// A step or a review running on the puzzle board. Every word it shows was approved by Chase on 2026-12-12 or is
/// already the Puzzles page's.
struct Lesson: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        case step(journey: String, index: Int)
        case review
        case placement
    }

    var kind: Kind
    var parts: [Part] = []

    /// A step names its idea above the board. Review and placement test the eye, so they name only the side.
    var named: Bool {
        guard case .step = kind else { return false }
        return !parts.indices.contains(part) || parts[part] != .mix
    }
    var part = 0
    /// The puzzle within the part, the concept position, or the review item.
    var at = 0
    var concepts: [Puzzle] = []
    /// The fork from the player's own games on the board.
    var own: String?
    /// The goal start on the board, while the goal part runs.
    var goal: Int?
    var items: [ReviewItem] = []
    var probes: [Placement.Probe] = []
    var results: [Placement.Probe: Bool] = [:]
    var counted = 0
    var clean = 0
    var theme = ""
    var rung: Rung?
    var hint: String?
    var recorded = false
    var finished = false

    var currentPart: Part? { parts.indices.contains(part) ? parts[part] : nil }
    var isConcept: Bool { currentPart == .concept && !finished }

    static func size(of part: Part) -> Int {
        switch part {
        case .guided, .stretch: 3
        case .goal: 2
        case .concept: 0
        default: 5
        }
    }

    static func easier(_ part: Part) -> Double {
        switch part {
        case .guided: 200
        case .stretch: -200
        default: 0
        }
    }
}

enum LessonWords {
    static let hint = PuzzleAction(id: "lesson.hint", title: "Hint")
    static let back = PuzzleAction(id: "lesson.back", title: "Back")
    static let next = PuzzleAction(id: "lesson.next", title: "Next")
    static let done = PuzzleAction(id: "lesson.done", title: "Done for today")
    static func nextUp(_ name: String) -> PuzzleAction { PuzzleAction(id: "lesson.nextup", title: "Next up, \(name)") }

    static let review = "Today’s review"
    static let underway = "Underway"
    static let all = "All journeys"
    static let allLine = "Five journeys, from the first tactic to the last pawn"
    static let jump = "Jump to any step you like. It becomes yours once you clear it in the mixed round, where nothing wears a name."

    static func tally(clean: Int, counted: Int, passed: Bool) -> String {
        let tally = "\(clean) of \(counted) on the first try."
        return passed ? tally + " One more clean pass tomorrow and this step is yours." : tally
    }

    static func reviewCaption(_ count: Int) -> String { "about \(count) min" }
}

enum OpeningStage: Sendable, Hashable { case level, firstThree }

/// The answers gathered across the opening card's three pages, kept until "Set off".
struct OpeningDraft: Sendable, Hashable {
    var level: Level?
    var joins: [String: Int] = [:]
    var picks: [String] = []
    var minutes = DailyCap().minutes

    mutating func choose(_ level: Level) {
        self.level = level
        picks = level.picks
    }

    mutating func swap(_ id: String) {
        guard let at = picks.firstIndex(of: id), let from = Catalog.all.firstIndex(where: { $0.id == id }) else { return }
        let count = Catalog.all.count
        for offset in 1..<count where !picks.contains(Catalog.all[(from + offset) % count].id) {
            picks[at] = Catalog.all[(from + offset) % count].id
            return
        }
    }
}

/// What the model holds for Journeys: the journal, the journey puzzle set, and which journey's page is open.
@MainActor @Observable
public final class JourneyDesk {
    public internal(set) var journal = Journal()
    /// The journey whose steps the Journeys page shows, or nil for every journey.
    public internal(set) var focus: String?
    /// The opening card's page, while it is open or waiting to reopen.
    var opening: OpeningStage = .level
    var draft = OpeningDraft()
    /// The player's Lichess puzzle rating and how many puzzles earned it, read at sign-in.
    var lichessPuzzles: PerfStat?

    @ObservationIgnored var defaults: UserDefaults?
    @ObservationIgnored var set: PuzzleSet?
    @ObservationIgnored var source: @Sendable () throws -> PuzzleSet = { try JourneyPuzzles.bundled() }
    @ObservationIgnored private var stepEntries: [String: [PuzzleSet.Entry]] = [:]

    static let journalKey = "bedford.journeys"

    public init() {}

    func load(_ defaults: UserDefaults?) {
        self.defaults = defaults
        guard let data = defaults?.data(forKey: Self.journalKey) else { return }
        guard let stored = try? JSONDecoder().decode(Journal.self, from: data) else {
            // A journal this build cannot read, perhaps from a newer one, is set aside rather than written over.
            defaults?.set(data, forKey: Self.journalKey + ".unread")
            return
        }
        journal = stored
    }

    func save() {
        if let data = try? JSONEncoder().encode(journal) { defaults?.set(data, forKey: Self.journalKey) }
    }

    func puzzleSet() -> PuzzleSet? {
        if set == nil { set = try? source() }
        return set
    }

    func entries(for step: Step, in journey: Journey) async -> [PuzzleSet.Entry] {
        let key = journey.id + "/" + step.id
        if let kept = stepEntries[key] { return kept }
        guard let set = puzzleSet() else { return [] }
        let found = await Task.detached(priority: .userInitiated) { step.entries(in: set) }.value
        stepEntries[key] = found
        return found
    }

    var underway: [Journey] { journal.active.compactMap(Self.journey) }

    static func journey(_ id: String) -> Journey? { Catalog.all.first { $0.id == id } }

    /// Nothing chosen yet: the Journeys page opens the level question.
    var needsOpening: Bool { journal.level == nil && journal.active.isEmpty }

    /// Probes are served at the Lichess rating once it rests on enough puzzles, otherwise at the level's.
    var placementTarget: Double? {
        guard let rating = lichessPuzzles?.rating, (lichessPuzzles?.games ?? 0) >= 20 else { return nil }
        return Double(rating)
    }

    func update(_ change: (inout Journal) -> Void) {
        change(&journal)
        save()
    }

    /// Reads finished games not read before for forks the player walked past, thirty at most each time.
    func scan(_ games: [FinishedGame], me: String) async {
        let fresh = Array(games.filter { journal.ownAccount != me.lowercased() || !journal.scannedGames.contains($0.id) }.prefix(30))
        guard !fresh.isEmpty else { return }
        let readable = fresh.compactMap { ForkFinder.Game($0, me: me) }
        let found = await Task.detached(priority: .utility) { ForkFinder.scan(readable) }.value
        update { $0.addScanned(games: fresh.map(\.id), found: found, account: me) }
    }
}

extension ForkFinder.Game {
    /// A standard game the player took part in, with its moves. Anything else is not read.
    init?(_ game: FinishedGame, me: String) {
        let me = me.lowercased()
        guard game.variant == "standard", let moves = game.moves, !moves.isEmpty else { return nil }
        let side: Side
        if game.players.white.user?.id == me { side = .white } else if game.players.black.user?.id == me { side = .black } else { return nil }
        self.init(id: game.id, sans: moves.split(separator: " ").map(String.init), player: side)
    }
}
