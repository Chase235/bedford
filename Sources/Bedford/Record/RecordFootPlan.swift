import Foundation
import Game

enum RecordMode: Equatable, Sendable {
    case none, play, review, watch
}

/// What the foot of the record carries, decided from the model's values and nothing else, so each mode's foot can be
/// read without drawing it.
struct RecordFootPlan: Equatable {
    struct Evaluating: Equatable {
        /// Evaluate before the player asks. Stop once an answer is shown or being waited for.
        var buttonTitle: String
        var isRunning: Bool
        var reading: EvaluationReading?
        var source: String?
        var lines: [String]
        /// One plain line: why the lock refused, what withdrew the answer, or why it failed.
        var note: String?
    }

    var mode: RecordMode
    var actions: [GameAction] = []
    var evaluating: Evaluating?
    var transport: WatchControls?
    var reviewNote: String?
    var words = FootWords()
    var depth: ReviewDepthState?
    /// Nil when the open game cannot be kept, else whether it is.
    var keep: Bool?

    static let watchHint = "Space plays. Arrows step."
    static let evaluateHint = "Evaluate asks for the engine's view of this position."

    /// The foot's words are short so the three sit on one line at every sidebar width. The menu, the palette and the
    /// screen reader keep the full title.
    static func word(for action: GameAction) -> String {
        switch action.kind {
        case .offerDraw: "Draw"
        case .askTakeback: "Takeback"
        default: action.title
        }
    }

    /// One line, said before the press: a tap on Resign does nothing, and this is why.
    var holdHint: String? {
        actions.first { $0.hold != nil }.map { "Hold \($0.title) for one second." }
    }

    static func make(surface: Surface, play: PlayState?, replay: ReplayState?) -> RecordFootPlan {
        switch surface {
        case .overview:
            return RecordFootPlan(mode: .none)
        case .puzzle:
            return RecordFootPlan(mode: .play)
        case .game:
            guard let play else { return RecordFootPlan(mode: .none) }
            return RecordFootPlan(
                mode: .play, actions: play.actions.filter { !StageView.statusKinds.contains($0.kind) && $0.kind != .clearLine },
                reviewNote: play.reviewNote, words: play.words)
        case .review, .watch:
            guard let replay else { return RecordFootPlan(mode: .none) }
            if replay.mode == .watch { return RecordFootPlan(mode: .watch, transport: replay.watch, depth: replay.depth) }
            let shown = replay.evaluation
            let working = replay.isEvaluating
            let evaluating = Evaluating(
                buttonTitle: shown != nil || working ? "Stop" : "Evaluate", isRunning: shown != nil || working,
                reading: shown.map { EvaluationReading.make($0.score) },
                source: shown.map { EvaluationReading.sourceLine($0) },
                lines: shown.map { EvaluationReading.lines($0, from: replay.board.position) } ?? [],
                note: replay.evaluationLine ?? (working && shown == nil ? "Asking for an evaluation." : nil))
            return RecordFootPlan(mode: .review, evaluating: evaluating, depth: replay.depth)
        }
    }
}
