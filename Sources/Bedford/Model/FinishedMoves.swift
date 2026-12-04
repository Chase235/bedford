import Rules
import Synchronization

/// The moves of a finished game's score, replayed once. Opening a game in Review would otherwise replay it on the
/// main thread every time, and a score does not change.
enum FinishedMoves {
    private static let held = Mutex<[String: [Move]?]>([:])

    static func moves(of text: String) -> [Move]? {
        if let known = held.withLock({ $0[text] }) { return known }
        var position = Position.start
        var moves: [Move]? = []
        for token in text.split(separator: " ") {
            guard let move = position.move(san: String(token)), let next = position.applying(move) else {
                moves = nil
                break
            }
            moves?.append(move)
            position = next
        }
        held.withLock { held in
            if held.count >= 128 { held.removeAll() }
            held[text] = .some(moves)
        }
        return moves
    }
}
