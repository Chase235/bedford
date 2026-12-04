import FairPlay
import Foundation
import Review
import Rules

/// What a whole-game review adds to Review and Watch, as the views draw it. A nil part is not shown.
public struct ReviewDepthState: Sendable, Hashable {
    /// The opening's name, shown only on a game opened under a viewing permit.
    public var opening: String?
    public var isAnalysing = false
    /// "Analysing, move 14 of 62."
    public var progress: String?
    /// "Accuracy: White 91, Black 84"
    public var accuracy: String?
    /// One plain line: why the pass stopped, failed or was withdrawn.
    public var note: String?
    /// The notation mark after a move, by ply.
    public var marks: [Int: String] = [:]
    public var markedPlies: [Int] = []
    /// What each mark says aloud, by ply.
    public var spoken: [Int: String] = [:]

    public var line: String? { progress ?? accuracy ?? note }

    public func nextMarked(after ply: Int) -> Int? { markedPlies.first { $0 > ply } }
    public func previousMarked(before ply: Int) -> Int? { markedPlies.last { $0 < ply } }
}

/// What the open game holds of its review. The pass and its result live only while `permit` does.
struct ReviewDepthSession {
    var opening: OpeningName?
    var openingAsked = false
    var task: Task<Void, Never>?
    var generation = 0
    var isRunning = false
    var done = 0
    /// The newest evaluation permit of the pass. When it ends, everything the pass showed goes.
    var permit: EvaluationPermit?
    var result: GameAnalysis?
    var note: String?

    mutating func endRun(note: String?) {
        task?.cancel()
        task = nil
        generation += 1
        isRunning = false
        done = 0
        permit = nil
        result = nil
        self.note = note
    }
}

enum ReviewDepthWords {
    static let withdrawn = "A game started or ended, so the analysis was withdrawn. Analyse again when the games are quiet."
    static let notSetUp = "Analysis is not set up here. Step through the game and judge it yourself."

    static func progress(done: Int, of total: Int) -> String {
        "Analysing, move \(min(max(done, 1), max(total, 1))) of \(max(total, 1))."
    }

    static func accuracy(_ analysis: GameAnalysis) -> String {
        let parts = [analysis.whiteAccuracy.map { "White \($0)" }, analysis.blackAccuracy.map { "Black \($0)" }].compactMap { $0 }
        return parts.isEmpty ? "No move to grade." : "Accuracy: " + parts.joined(separator: ", ")
    }
}

extension ReviewDepthSession {
    /// The drawn value. A pass or a result whose permit has ended shows nothing, whatever else has run.
    func state(plyCount: Int) -> ReviewDepthState {
        var state = ReviewDepthState(opening: opening?.name, note: note)
        let live = permit?.isValid ?? false
        if isRunning {
            guard permit == nil || live else { return state }
            state.isAnalysing = true
            state.progress = ReviewDepthWords.progress(done: done, of: plyCount)
            state.note = nil
        } else if let result, live {
            state.accuracy = ReviewDepthWords.accuracy(result)
            state.marks = result.judgments.mapValues(\.mark)
            state.spoken = result.judgments.mapValues(\.word)
            state.markedPlies = result.markedPlies
            state.note = nil
        }
        return state
    }
}

extension ReplayState {
    /// Sets the review's parts and writes each mark after its move, as notation does.
    mutating func apply(_ depth: ReviewDepthState) {
        self.depth = depth
        guard !depth.marks.isEmpty else { return }
        // The mark's word, so the status line says what the notation shows.
        if let word = depth.spoken[ply] { statusLine += " " + word.prefix(1).uppercased() + word.dropFirst() + "." }
        moves = moves.map { row in
            var row = row
            if let ply = row.whitePly, let mark = depth.marks[ply], let san = row.white { row.white = san + mark }
            if let ply = row.blackPly, let mark = depth.marks[ply], let san = row.black { row.black = san + mark }
            return row
        }
    }
}
