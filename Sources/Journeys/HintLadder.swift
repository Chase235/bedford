import Foundation

/// The five rungs, from a nudge to the full answer (VanLehn's step-level help; engine report D7).
public enum Rung: Int, Sendable, Codable, CaseIterable, Comparable {
    /// Where to look: "What's undefended?"
    case look
    /// The idea: "There's a fork in here somewhere."
    case idea
    /// The piece or square that starts it.
    case piece
    /// The move itself.
    case move
    /// The worked line with its reason.
    case line

    public static func < (a: Rung, b: Rung) -> Bool { a.rawValue < b.rawValue }

    /// From this rung on, the answer has been shown.
    public static let answer = Rung.move
}

/// The facts each rung is built from. Slice 5's fact sheet fills these; nothing here is guessed.
public struct HintFacts: Sendable, Hashable, Codable {
    /// What to look at, as a key the words table turns into a question.
    public var focus: String
    /// The Lichess theme the step teaches.
    public var theme: String
    /// The square of the piece that starts the idea.
    public var square: String
    /// The solving line in UCI, first move first.
    public var line: [String]

    public init(focus: String, theme: String, square: String, line: [String]) {
        self.focus = focus
        self.theme = theme
        self.square = square
        self.line = line
    }
}

/// One puzzle's hints and mistakes, and the grade they add up to.
public struct HintLadder: Sendable, Hashable, Codable {
    /// Asking again within this many seconds of the last rung makes the next one wait out the rest.
    /// A planning figure until timing logs exist.
    public static let dwell: TimeInterval = 5

    public let facts: HintFacts
    public private(set) var shown: Rung?
    private var shownAt: Date?
    public private(set) var wrongMoves = 0

    public init(facts: HintFacts) {
        self.facts = facts
    }

    /// When the next rung may appear. Fast skipping is slowed, never refused.
    public func nextReady(now: Date) -> Date {
        guard let shownAt else { return now }
        return max(now, shownAt + Self.dwell)
    }

    /// Climbs one rung and returns it, or nil when the last rung is already shown.
    /// The caller waits until `nextReady` before calling.
    public mutating func climb(now: Date) -> Rung? {
        let next = shown.map { Rung(rawValue: $0.rawValue + 1) } ?? .look
        guard let next else { return nil }
        shown = next
        shownAt = now
        return next
    }

    public mutating func recordWrongMove() {
        wrongMoves += 1
    }

    /// First try means no hint and no wrong move. Only this counts as a win for the skill tracker.
    public var firstTry: Bool { shown == nil && wrongMoves == 0 }

    /// The review grade for a solve, or for giving up. Seeing the move counts as a miss.
    public func grade(solved: Bool) -> Grade {
        if !solved { return .again }
        if let shown, shown >= Rung.answer { return .again }
        return firstTry ? .good : .hard
    }
}

/// "Why does this move work?" asked as a choice and checked against the puzzle's tags, never graded as free text.
public struct SelfExplanation: Sendable, Hashable {
    public let choices: [String]
    public let right: Set<String>

    /// The step's theme, plus distractors: its confusable partners first, then the journey's other
    /// themes, never a theme the puzzle carries. Choices are sorted so the answer has no fixed place.
    public init?(theme: String, puzzleThemes: [String], journeyThemes: [String], count: Int = 3) {
        let carried = Set(puzzleThemes)
        guard carried.contains(theme) else { return nil }
        var pool: [String] = []
        for t in Confusable.partners(of: theme) + journeyThemes where !carried.contains(t) && !pool.contains(t) {
            pool.append(t)
        }
        guard pool.count >= count - 1 else { return nil }
        choices = ([theme] + pool.prefix(count - 1)).sorted()
        right = [theme]
    }

    public func check(_ choice: String) -> Bool { right.contains(choice) }
}
