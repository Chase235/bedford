import Review
import Testing

@testable import Journeys

struct CatalogTests {
    @Test func idsAreUniqueAndThemesAreBundled() {
        #expect(Set(Catalog.all.map(\.id)).count == 5)
        for journey in Catalog.all {
            #expect(Set(journey.steps.map(\.id)).count == journey.steps.count)
            #expect(journey.steps.last?.parts == [.mix])
            for step in journey.steps {
                #expect(step.themes.allSatisfy(JourneyPuzzlesTests.themes.contains), "\(journey.id)/\(step.id)")
                #expect(!step.themes.isEmpty || step.parts.contains(.goal) || step.ownGames, "\(journey.id)/\(step.id)")
            }
        }
    }

    @Test func forksConceptPositionsShowTheirStep() throws {
        let set = try JourneyPuzzles.bundled()
        for step in Catalog.forks.steps where !step.concept.isEmpty {
            let filter = try #require(step.filter)
            for id in step.concept {
                let entry = try #require(set.entries.first { $0.id == id })
                #expect(filter.matches(try set.puzzle(entry)), "\(step.id) \(id)")
            }
        }
    }

    @Test func everyForksStepHasEnoughPuzzles() throws {
        let set = try JourneyPuzzles.bundled()
        for step in Catalog.forks.steps where !step.ownGames {
            let count = step.entries(in: set).count
            #expect(count >= 60, "\(step.id) has \(count)")
        }
    }
}

@Suite struct StepFilterTests {
    @Test func everyPuzzleStepHasEnoughPuzzlesAndItsExamplesBelongToIt() throws {
        let set = try JourneyPuzzles.bundled()
        for journey in Catalog.all {
            for step in journey.steps where !step.themes.isEmpty {
                let pool = step.entries(in: set)
                #expect(pool.count >= 40, "\(journey.id)/\(step.id) has \(pool.count)")
                let ids = Set(pool.map(\.id))
                for id in step.concept { #expect(ids.contains(id), "\(journey.id)/\(step.id) example \(id)") }
            }
        }
    }

    @Test func moveSafetyServesNoMatesAndRookEndingsServeRookEndings() throws {
        let set = try JourneyPuzzles.bundled()
        for step in Catalog.moveSafety.steps where step.filter != nil {
            for entry in step.entries(in: set).prefix(40) {
                #expect(try set.puzzle(entry).record.positions.last?.isCheckmate != true)
            }
        }
        let behind = Catalog.rookEndings.steps.first { $0.id == "behind" }!
        for entry in behind.entries(in: set).prefix(40) {
            #expect(try set.puzzle(entry).record.start.pieces.values.allSatisfy { [.king, .rook, .pawn].contains($0.kind) })
        }
    }

    @Test func aReasonSpeaksOfTheMovePlayed() throws {
        let set = try JourneyPuzzles.bundled()
        let puzzle = try set.puzzle(id: "W8kXa")
        #expect(HintWords.reason(puzzle: puzzle, ply: 1) == "Kxg6 takes the bishop on g6.")
    }
}
