import Review
import Rules
import Testing

@testable import Journeys

@Suite struct GoalTests {
    static var goalSteps: [Step] { Catalog.all.flatMap(\.steps).filter { $0.parts.contains(.goal) } }

    @Test func everyGoalStepHasStarts() {
        #expect(Self.goalSteps.count == 9)
        for step in Self.goalSteps { #expect((step.goal?.starts.count ?? 0) >= 5, "\(step.id)") }
    }

    @Test(arguments: goalSteps) func perfectPlayMeetsTheGoal(step: Step) throws {
        let goal = try #require(step.goal)
        let oracle = GoalOracle(goal)
        for index in goal.starts.indices {
            let puzzle = try #require(goal.puzzle(index, id: "g"), "\(step.id) \(index)")
            var run = PuzzleRun(puzzle: puzzle, oracle: oracle)
            var moves = 0
            while run.phase == .solving, moves < 60, let position = run.positions.last, let move = oracle.best(in: position) {
                let result = run.play(move)
                #expect(result != .wrong, "\(step.id) \(index) \(move.uci)")
                moves += 1
            }
            #expect(run.phase == .solved, "\(step.id) \(index) after \(moves)")
            #expect(run.firstResult == true)
        }
    }

    @Test func throwingAwayTheWinIsWrong() throws {
        let goal = try #require(Catalog.endgameBasics.steps.first { $0.id == "queen-mate" }?.goal)
        let puzzle = try #require(goal.puzzle(0, id: "g"))
        var run = PuzzleRun(puzzle: puzzle, oracle: GoalOracle(goal))
        let position = try #require(run.positions.last)
        let blunder = try #require(position.legalMoves().first { move in
            position.applying(move).flatMap(Tablebase.outcome) != .loss
        })
        #expect(run.play(blunder) == .wrong)
        #expect(run.misses == 1)
    }

    @Test func goalsCountTowardTheStep() throws {
        let journey = Catalog.endgameBasics
        let step = journey.steps[0]
        var journal = Journal()
        #expect(journal.nextGoal(for: step, in: journey) == 0)
        journal.recordGoal(0, step: step, in: journey, firstTry: true, now: .now)
        #expect(journal.nextGoal(for: step, in: journey) == 1)
        #expect(journal.progress(step, in: journey).firstTries == 1)
    }
}
