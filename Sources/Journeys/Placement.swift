import Review

/// The player's own answer to "How's your chess these days?". The words are Chase's, approved 2026-12-12.
public enum Level: Int, Sendable, Hashable, Codable, CaseIterable {
    case new, developing, club, strong, expert

    public var answer: String {
        switch self {
        case .new: "I move what’s in front of me and hope for the best."
        case .developing: "I spot forks in puzzles, then walk directly past them in my games."
        case .club: "I have a few openings I trust and a plan once they run out."
        case .strong: "I see a few moves ahead, and my blunders are rare enough that I replay them in my head for days after."
        case .expert: "Club champions don’t love finding my name on the pairings."
        }
    }

    public var name: String {
        switch self {
        case .new: "New"
        case .developing: "Developing"
        case .club: "Club"
        case .strong: "Strong"
        case .expert: "Expert"
        }
    }

    /// The puzzle rating placement probes are served at.
    public var rating: Double { [900, 1200, 1500, 1800, 2100][rawValue] }

    /// The three journeys picked to start, by id.
    public var picks: [String] {
        switch self {
        case .new, .developing: ["move-safety", "forks", "mating-nets"]
        case .club: ["move-safety", "forks", "rook-endings"]
        case .strong, .expert: ["forks", "mating-nets", "rook-endings"]
        }
    }

    /// Where a puzzle journey begins when placement is skipped.
    var trustedStep: Int { [0, 1, 3, 4, 5][rawValue] }

    /// The closest level to a Lichess puzzle rating, offered as the first answer. The player can pick another.
    public init(puzzleRating rating: Int) {
        self = Level.allCases.min { abs(Double(rating) - $0.rating) < abs(Double(rating) - $1.rating) } ?? .club
    }
}

/// Ten fixed-difficulty puzzles that find where each puzzle journey begins. They move the theme estimates but never
/// the puzzle rating, and nothing here counts toward mastery.
public enum Placement {
    public static let count = 10
    static let spread: [(journey: Journey, probes: Int)] = [(Catalog.moveSafety, 4), (Catalog.forks, 3), (Catalog.matingNets, 3)]

    public struct Probe: Sendable, Hashable {
        public let journey: String
        public let step: Int
        public let theme: String
        public let puzzle: String
    }

    /// The steps a journey can be probed at: every step with puzzles, the final mix aside.
    static func probeable(_ journey: Journey) -> [Int] {
        journey.steps.indices.filter { !journey.steps[$0].themes.isEmpty && journey.steps[$0].id != "mix" }
    }

    /// Evenly spaced steps from each puzzle journey, each with an unseen puzzle near the target, or the level's rating.
    public static func probes(level: Level, set: PuzzleSet, target: Double? = nil) -> [Probe] {
        let picker = PracticePicker(entries: set.entries)
        var seen: Set<String> = []
        var out: [Probe] = []
        for (journey, n) in spread {
            let steps = probeable(journey)
            guard !steps.isEmpty else { continue }
            for k in 0..<n {
                let index = steps[min(steps.count - 1, k * steps.count / n)]
                let step = journey.steps[index]
                guard let theme = step.themes.first,
                    let entry = picker.next(theme: theme, target: target ?? level.rating, seen: seen)
                else { continue }
                seen.insert(entry.id)
                out.append(Probe(journey: journey.id, step: index, theme: theme, puzzle: entry.id))
            }
        }
        return out
    }

    /// Where each journey begins: at the first probed step that was missed, or one past the last one solved.
    /// A journey with no probes begins at its first step.
    public static func joins(results: [Probe: Bool]) -> [String: Int] {
        var out: [String: Int] = [:]
        for journey in Catalog.all {
            let mine = results.keys.filter { $0.journey == journey.id }.sorted { $0.step < $1.step }
            guard !mine.isEmpty else {
                out[journey.id] = 0
                continue
            }
            if let missed = mine.first(where: { results[$0] == false }) {
                out[journey.id] = missed.step
            } else {
                out[journey.id] = min(mine.last!.step + 1, journey.steps.count - 1)
            }
        }
        return out
    }

    /// Where each journey begins when the player skips placement and trusts their own answer. A trusted answer never
    /// skips a step that puzzles cannot test, such as a played-out ending, so no one starts past the lessons they
    /// never saw.
    public static func trusted(_ level: Level) -> [String: Int] {
        var out: [String: Int] = [:]
        for journey in Catalog.all {
            let steps = probeable(journey)
            let untested = journey.steps.indices.first { journey.steps[$0].themes.isEmpty && journey.steps[$0].id != "mix" }
            out[journey.id] = steps.isEmpty ? 0 : min(level.trustedStep, steps.last!, untested ?? .max)
        }
        return out
    }
}

/// Small numbers as words, for "Seven steps, and you join at the fourth".
public enum Counted {
    static let cardinals = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    static let ordinals = ["", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]

    public static func joinLine(steps: Int, join: Int) -> String {
        let count = steps < cardinals.count ? cardinals[steps] : String(steps)
        let at = join + 1 < ordinals.count ? ordinals[join + 1] : "step \(join + 1)"
        return count.prefix(1).uppercased() + count.dropFirst() + " steps, and you join at the " + at
    }
}
