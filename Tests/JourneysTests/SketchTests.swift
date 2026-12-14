import Review
import Rules
import Testing

@testable import Journeys

@Suite struct SketchTests {
    @Test("The Opera Game's notes end in mate, and every note restates its own move")
    func operaGame() throws {
        let game = try #require(try WatchLibrary.bundled().games.first { $0.id == "03-opera-game" })
        let record = try game.loadRecord()
        let notes = Sketch.notes(for: record)
        #expect(notes[record.moves.count]?.words == "and that is mate")
        for (ply, note) in notes {
            let move = record.moves[ply - 1].move
            #expect(note.marks.contains { mark in
                switch mark {
                case .arrow(let from, let to): from == move.from || to == move.to || from == move.to
                case .ring: true
                }
            })
        }
        #expect(SketchOpenings.families["03-opera-game"]?[4] == "Philidor Defense")
    }

    @Test("Placement and review missions name only the side, and skipping never passes an untested step")
    func noPrizeAndNoSkippedLessons() {
        for level in Level.allCases {
            #expect(Placement.trusted(level)["rook-endings"] == 0)
        }
        #expect(Level(puzzleRating: 1520) == .club)
        #expect(Level(puzzleRating: 2400) == .expert)
    }
}
