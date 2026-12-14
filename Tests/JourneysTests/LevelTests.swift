import Testing

@testable import Journeys

@Suite struct LevelTests {
    @Test("Skipping the placement never passes an untested step, and a puzzle rating picks the nearest level")
    func skipAndRating() {
        for level in Level.allCases {
            #expect(Placement.trusted(level)["rook-endings"] == 0)
        }
        #expect(Level(puzzleRating: 1520) == .club)
        #expect(Level(puzzleRating: 2400) == .expert)
    }
}
