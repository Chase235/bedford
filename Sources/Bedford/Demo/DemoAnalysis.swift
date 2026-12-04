import Foundation
import Rules

/// Scores for every position of the demo's first finished game, recorded once from the engine on this Mac at depth 16
/// on 2026-11-29. The demo's evaluator reads them, so a whole-game pass shows real marks with no engine and no network.
enum DemoAnalysis {
    struct Recorded {
        /// The body of a cloud answer's score, from White's side.
        var score: String
        var best: String
    }

    private static let moves = "e4 e5 Nf3 d6 Bc4 Bg4 Nc3 g6 Nxe5 Bxd1 Bxf7+ Ke7 Nd5#"
    private static let scores: [(String, String)] = [
        (#""cp":34"#, "e2e4"), (#""cp":30"#, "e7e5"), (#""cp":26"#, "g1f3"), (#""cp":15"#, "b8c6"),
        (#""cp":54"#, "d2d4"), (#""cp":43"#, "f8e7"), (#""cp":60"#, "d2d4"), (#""cp":54"#, "b8c6"),
        (#""cp":257"#, "f3e5"), (#""cp":247"#, "d6e5"), (#""mate":2"#, "c4f7"), (#""mate":1"#, "e8e7"),
        (#""mate":1"#, "c3d5"),
    ]

    private static let table: [PositionKey: Recorded] = {
        var table: [PositionKey: Recorded] = [:]
        var position = Position.start
        let sans = moves.split(separator: " ").map(String.init)
        for (index, entry) in scores.enumerated() {
            table[position.key] = Recorded(score: entry.0, best: entry.1)
            guard index < sans.count, let move = position.move(san: sans[index]), let next = position.applying(move) else { break }
            position = next
        }
        return table
    }()

    static func recorded(for position: Position) -> Recorded? { table[position.key] }
}
