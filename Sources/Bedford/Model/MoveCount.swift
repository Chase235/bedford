/// A move is a pair of half-moves, as chess counts them: half-move 13 of 148 is move 7 of 74.
enum MoveCount {
    static func text(ply: Int, total: Int) -> String { "Move \((ply + 1) / 2) of \((total + 1) / 2)" }
}
