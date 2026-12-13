import Rules
import Testing

@testable import Journeys

@Suite struct TablebaseTests {
    @Test func theTablesLoadAndKnowTheBasics() throws {
        #expect(Tablebase.isReady)
        let queen = try #require(Position(fen: "8/8/8/4k3/8/8/8/K6Q w - - 0 1"))
        #expect(Tablebase.outcome(queen) == .win)
        #expect((Tablebase.dtz(queen) ?? 0) > 0)
        let bare = try #require(Position(fen: "8/8/8/4k3/8/8/8/K6Q b - - 0 1"))
        #expect(Tablebase.outcome(bare) == .loss)
        let lucena = try #require(Position(fen: "1K1k4/1P6/8/8/8/8/r7/2R5 w - - 0 1"))
        #expect(Tablebase.outcome(lucena) == .win)
        let philidor = try #require(Position(fen: "4k3/7r/8/3PK3/8/8/8/R7 b - - 0 1"))
        #expect(Tablebase.outcome(philidor) != nil)
    }
}
