import Foundation
import Rules
import Synchronization

/// A seed's moves, replayed once per run. The seeds never change and every demo world asks for the same ones.
enum DemoSeedMoves {
    private static let held = Mutex<[String: [Move]]>([:])

    static func moves(of seed: DemoData.Seed, from start: Position) -> [Move] {
        let key = seed.id + "|" + (seed.fen ?? "") + "|" + seed.san.joined(separator: " ")
        if let known = held.withLock({ $0[key] }) { return known }
        var moves: [Move] = []
        var position = start
        for text in seed.san {
            guard let move = position.move(san: text), let next = position.applying(move) else { break }
            moves.append(move)
            position = next
        }
        held.withLock { $0[key] = moves }
        return moves
    }
}
