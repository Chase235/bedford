import Dispatch
import Rules
import Synchronization

/// The squares and pieces of a position, for a cheap test of how far apart two positions are.
struct Placement: Sendable {
    let cells: [UInt8]

    init(_ position: Position) {
        var cells = [UInt8](repeating: 0, count: 64)
        for (square, piece) in position.pieces {
            let kind = PieceKind.allCases.firstIndex(of: piece.kind)! + 1
            cells[square.file * 8 + square.rank] = UInt8(kind + (piece.side == .white ? 0 : 6))
        }
        self.cells = cells
    }

    func distance(to other: Placement) -> Int {
        var count = 0
        for index in 0..<64 where cells[index] != other.cells[index] { count += 1 }
        return count
    }
}

/// A game in progress with everything one position away from it, worked out once.
struct StandingGame: Sendable {
    struct Child: Sendable {
        let position: Position
        let key: PositionKey
        let placement: Placement
    }

    let key: PositionKey
    let placement: Placement
    let children: [Child]

    init(_ position: Position) {
        key = position.key
        placement = Placement(position)
        children = position.legalMoves().compactMap { move in
            position.applying(move).map { Child(position: $0, key: $0.key, placement: Placement($0)) }
        }
    }

    /// Whether `candidate` is this position or lies one or two legal moves from it.
    ///
    /// One move changes at most four squares (castling), so two moves change at most eight. That bounds the
    /// work to the few positions near enough to matter, and the move check after it is exact.
    func reaches(_ candidate: Position, key candidateKey: PositionKey, placement candidatePlacement: Placement) -> Bool {
        if candidateKey == key { return true }
        guard placement.distance(to: candidatePlacement) <= 8 else { return false }
        for child in children {
            if child.key == candidateKey { return true }
            guard child.placement.distance(to: candidatePlacement) <= 4 else { continue }
            for move in child.position.legalMoves() {
                if let next = child.position.applying(move), next.key == candidateKey { return true }
            }
        }
        return false
    }

    /// Builds each distinct position across cores. Positions already in `known` are reused.
    static func build(
        _ positions: [Position], reusing known: [PositionKey: StandingGame]
    ) -> [PositionKey: StandingGame] {
        var result: [PositionKey: StandingGame] = [:]
        var todo: [(PositionKey, Position)] = []
        for position in positions {
            let key = position.key
            if result[key] != nil || todo.contains(where: { $0.0 == key }) { continue }
            if let hit = known[key] { result[key] = hit } else { todo.append((key, position)) }
        }
        let work = todo
        let slots = Mutex([StandingGame?](repeating: nil, count: work.count))
        DispatchQueue.concurrentPerform(iterations: work.count) { index in
            let built = StandingGame(work[index].1)
            slots.withLock { $0[index] = built }
        }
        let done = slots.withLock { $0 }
        for (index, entry) in work.enumerated() { result[entry.0] = done[index] }
        return result
    }
}
