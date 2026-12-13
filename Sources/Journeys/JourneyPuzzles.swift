import Foundation
import Review

/// The puzzles Journeys drills from, kept apart from the Puzzles screen's own set.
public enum JourneyPuzzles {
    public static func bundled() throws -> PuzzleSet {
        guard let folder = Bundle.module.url(forResource: "Puzzles", withExtension: nil),
            let text = try? String(contentsOf: folder.appendingPathComponent("journeys.csv"), encoding: .utf8)
        else { throw PuzzleError.missing }
        return PuzzleSet(text: text)
    }
}
