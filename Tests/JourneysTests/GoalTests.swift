import Review
import Rules
import Testing

@testable import Journeys

@Suite struct GoalTests {
    static var goalSteps: [Step] { Catalog.all.flatMap(\.steps).filter { $0.goal != nil } }

    @Test func everyGoalStepHasStarts() {
        #expect(Self.goalSteps.count == 8)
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
                if moves < 2, let taken = position.capturedSquare(for: move).flatMap({ position.pieces[$0] }) {
                    #expect(taken.kind == .pawn, "\(step.id) \(index) takes a hanging piece with \(move.uci)")
                }
                let result = run.play(move)
                #expect(result != .wrong, "\(step.id) \(index) \(move.uci)")
                moves += 1
            }
            #expect(run.phase == .solved, "\(step.id) \(index) after \(moves)")
            #expect(moves >= 3, "\(step.id) \(index) is over in \(moves)")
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

    @Test func goalsKeepTurningAfterEveryStartIsSeen() throws {
        let journey = Catalog.endgameBasics
        let step = journey.steps[0]
        let count = try #require(step.goal?.starts.count)
        var journal = Journal()
        var served: [Int] = []
        for _ in 0..<(count * 3) {
            let next = try #require(journal.nextGoal(for: step, in: journey))
            served.append(next)
            journal.recordGoal(next, step: step, in: journey, firstTry: true, now: .now)
        }
        #expect(Set(served.suffix(count)).count == count)
    }

    @Test func kingAndPawnStartsAreNotMetAtOnce() throws {
        let step = try #require(Catalog.endgameBasics.steps.first { $0.goal?.task == .queen })
        let goal = try #require(step.goal)
        let puzzle = try #require(goal.puzzle(0, id: "g"))
        let position = try #require(PuzzleRun(puzzle: puzzle, oracle: GoalOracle(goal)).positions.last)
        let king = try #require(position.legalMoves().first { position.pieces[$0.from]?.kind == .king })
        if case .met = GoalOracle(goal).judge(king, in: position, ply: 0) { Issue.record("a king move met \(step.id)") }
    }
}
