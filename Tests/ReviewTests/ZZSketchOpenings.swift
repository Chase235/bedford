import Foundation
import Rules
import Testing

@testable import Review

/// Writes Sources/Journeys/SketchOpenings.swift: the opening's family name for each game in the bundled library, at
/// each ply where it changes. The library never changes in a run, so its names are fixed data and the app never
/// looks a position up. Run with SKETCH_OPENINGS=1 after the library or the book changes.
@Suite struct SketchOpeningsWriter {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKETCH_OPENINGS"] == "1"))
    func write() async throws {
        let book = try #require(await OpeningBook.bundled())
        var lines: [String] = []
        for game in try WatchLibrary.bundled().games {
            let record = try game.loadRecord()
            var last: String?
            var marks: [String] = []
            for ply in 1...min(OpeningBook.searchMaxPlies, record.moves.count) {
                let cut = try GameRecord(tags: [:], start: record.start, moves: Array(record.moves.prefix(ply)))
                guard let named = book.name(in: cut), named.ply == ply else { continue }
                let family = String(named.name.split(separator: ":").first ?? Substring(named.name))
                if family != last { marks.append("\(ply): \"\(family)\"") }
                last = family
            }
            if !marks.isEmpty { lines.append("        \"\(game.id)\": [\(marks.joined(separator: ", "))],") }
        }
        let text = """
            /// The opening's family name for each game in the bundled classic library, at each ply where it changes.
            /// Written by ZZSketchOpenings from the lichess-org/chess-openings data set. Fixed data about fixed games,
            /// so the home board names its opening without looking up a position.
            public enum SketchOpenings {
                public static let families: [String: [Int: String]] = [
            \(lines.joined(separator: "\n"))
                ]
            }

            """
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try text.write(to: root.appendingPathComponent("Sources/Journeys/SketchOpenings.swift"), atomically: true, encoding: .utf8)
    }
}
