import Foundation
import Review
import Rules
import Testing

@testable import Journeys

// Run with GOAL_SCOUT=1. It writes Sources/Journeys/GoalStarts.swift from the bundled tables.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GOAL_SCOUT"] != nil)) struct ZZGoalScout {
    struct Rng: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    typealias Placed = [(Square, String)]

    static func fen(_ placed: Placed, white: Bool) -> String {
        var rows: [String] = []
        for rank in (0..<8).reversed() {
            var row = "", empty = 0
            for file in 0..<8 {
                if let (_, c) = placed.first(where: { $0.0.file == file && $0.0.rank == rank }) {
                    if empty > 0 { row += String(empty); empty = 0 }
                    row += c
                } else {
                    empty += 1
                }
            }
            if empty > 0 { row += String(empty) }
            rows.append(row)
        }
        return rows.joined(separator: "/") + (white ? " w" : " b") + " - - 0 1"
    }

    static func dist(_ a: Square, _ b: Square) -> Int { max(abs(a.file - b.file), abs(a.rank - b.rank)) }

    /// A legal position with this side to move: kings apart, no pawn on an end rank, the other side not in check.
    static func legal(_ placed: Placed, white: Bool) -> Position? {
        guard Set(placed.map { $0.0 }).count == placed.count,
            !placed.contains(where: { ($0.1 == "P" || $0.1 == "p") && ($0.0.rank == 0 || $0.0.rank == 7) }),
            let k = placed.first(where: { $0.1 == "K" })?.0, let kk = placed.first(where: { $0.1 == "k" })?.0, dist(k, kk) > 1,
            let other = Position(fen: fen(placed, white: !white)), !other.isCheck
        else { return nil }
        return Position(fen: fen(placed, white: white))
    }

    /// Takes back a king move of the side not to move, so the start has the table's side to move and an opening move.
    static func retract(_ placed: Placed, solverWhite: Bool, rng: inout Rng) -> (String, String)? {
        let king = solverWhite ? "k" : "K"
        guard let at = placed.firstIndex(where: { $0.1 == king }) else { return nil }
        let now = placed[at].0
        for (df, dr) in Board.kingSteps.shuffled(using: &rng) {
            guard let from = Square(file: now.file + df, rank: now.rank + dr) else { continue }
            var before = placed
            before[at].0 = from
            guard let start = legal(before, white: !solverWhite),
                let move = start.legalMoves().first(where: { $0.from == from && $0.to == now }),
                start.applying(move)?.fen.split(separator: " ").first == Position(fen: fen(placed, white: solverWhite))?.fen.split(separator: " ").first
            else { continue }
            return (start.fen, move.uci)
        }
        return nil
    }

    static func winningMoves(_ p: Position, keep: Outcome) -> Int {
        p.legalMoves().filter { move in
            guard let child = p.applying(move) else { return false }
            return (Tablebase.outcome(child)?.flipped ?? .draw) >= keep
        }.count
    }

    static func sq(_ rng: inout Rng, files: ClosedRange<Int> = 0...7, ranks: ClosedRange<Int> = 0...7) -> Square {
        Square(file: Int.random(in: files, using: &rng), rank: Int.random(in: ranks, using: &rng))!
    }

    static func length(_ task: Goal.Task, _ start: (String, String)) -> Int? {
        let goal = Goal(task, [(fen: start.0, opening: start.1)])
        guard let puzzle = goal.puzzle(0, id: "s") else { return nil }
        let oracle = GoalOracle(goal)
        var run = PuzzleRun(puzzle: puzzle, oracle: oracle)
        var moves = 0
        while run.phase == .solving, moves < 30, let position = run.positions.last, let move = oracle.best(in: position) {
            guard run.play(move) != .wrong else { return nil }
            moves += 1
        }
        return run.phase == .solved ? moves : nil
    }

    func find(_ name: String, _ task: Goal.Task, count: Int = 5, seed: UInt64, solverWhite: Bool = true, make: (inout Rng) -> Placed?, accept: (Position, Placed) -> Bool) -> String {
        var rng = Rng(state: seed)
        var found: [(String, String)] = []
        var tries = 0
        while found.count < count, tries < 400_000 {
            tries += 1
            guard let placed = make(&rng), let p1 = Self.legal(placed, white: solverWhite), accept(p1, placed),
                let start = Self.retract(placed, solverWhite: solverWhite, rng: &rng),
                !found.contains(where: { $0.0 == start.0 }), Self.length(task, start) != nil
            else { continue }
            found.append(start)
        }
        print("\(name): \(found.count) after \(tries)")
        return "    static let \(name): [(fen: String, opening: String)] = [\n"
            + found.map { "        (\"\($0.0)\", \"\($0.1)\")," }.joined(separator: "\n") + "\n    ]\n"
    }

    @Test func scout() throws {
        #expect(Tablebase.isReady)
        var out = "// Generated by Tests/JourneysTests/ZZGoalScout.swift from the bundled tables. Each start has the table's side\n// to move and the move it opens with.\n\nenum GoalStarts {\n"
        out += find("queenMate", .mate, seed: 1) { r in
            [(Self.sq(&r), "K"), (Self.sq(&r), "Q"), (Self.sq(&r, files: 2...5, ranks: 2...5), "k")]
        } accept: { p, pl in
            Tablebase.outcome(p) == .win && (Tablebase.dtz(p) ?? 0) >= 17 && Self.dist(pl[0].0, pl[2].0) >= 3
        }
        out += find("rookMate", .mate, seed: 2) { r in
            [(Self.sq(&r), "K"), (Self.sq(&r), "R"), (Self.sq(&r, files: 2...5, ranks: 2...5), "k")]
        } accept: { p, pl in
            Tablebase.outcome(p) == .win && (Tablebase.dtz(p) ?? 0) >= 27 && Self.dist(pl[0].0, pl[2].0) >= 3
        }
        out += find("ladder", .mate, seed: 3) { r in
            [(Self.sq(&r, ranks: 0...1), "K"), (Self.sq(&r, ranks: 0...2), "R"), (Self.sq(&r, ranks: 0...2), "R"), (Self.sq(&r, files: 2...5, ranks: 3...4), "k")]
        } accept: { p, pl in
            let d = Tablebase.dtz(p) ?? 0
            return Tablebase.outcome(p) == .win && (7...13).contains(d) && Self.dist(pl[0].0, pl[3].0) >= 4
        }
        out += find("square", .catchThePawn, seed: 4, solverWhite: false) { r in
            [(Self.sq(&r, ranks: 0...7), "K"), (Self.sq(&r, ranks: 1...3), "P"), (Self.sq(&r), "k")]
        } accept: { p, pl in
            Tablebase.outcome(p) == .draw && Self.winningMoves(p, keep: .draw) <= 2 && Self.dist(pl[2].0, pl[1].0) >= 3
                && Self.dist(pl[0].0, pl[1].0) >= 4
        }
        out += find("opposition", .queen, seed: 5) { r in
            let k = Self.sq(&r, files: 1...6, ranks: 2...4)
            guard let pawn = Square(file: k.file + Int.random(in: -1...1, using: &r), rank: k.rank - Int.random(in: 1...2, using: &r)),
                let kk = Square(file: k.file + Int.random(in: -1...1, using: &r), rank: k.rank + 2)
            else { return nil }
            return [(k, "K"), (pawn, "P"), (kk, "k")]
        } accept: { p, _ in
            Tablebase.outcome(p) == .win && Self.winningMoves(p, keep: .win) == 1
        }
        out += find("keySquares", .queen, seed: 6) { r in
            let pawn = Self.sq(&r, files: 1...6, ranks: 1...3)
            let k = Self.sq(&r, files: max(0, pawn.file - 2)...min(7, pawn.file + 2), ranks: pawn.rank...min(7, pawn.rank + 2))
            let kk = Self.sq(&r, files: max(0, pawn.file - 2)...min(7, pawn.file + 2), ranks: min(7, pawn.rank + 2)...7)
            return [(k, "K"), (pawn, "P"), (kk, "k")]
        } accept: { p, _ in
            Tablebase.outcome(p) == .win && Self.winningMoves(p, keep: .win) <= 2
        }
        out += find("cutOff", .queen, seed: 7) { r in
            let pawn = Self.sq(&r, files: 1...6, ranks: 3...4)
            let k = Self.sq(&r, files: max(0, pawn.file - 1)...min(7, pawn.file + 1), ranks: pawn.rank...min(7, pawn.rank + 1))
            let side = Bool.random(using: &r) ? 1 : -1
            guard let kk = Square(file: pawn.file + side * Int.random(in: 2...4, using: &r), rank: Int.random(in: 4...7, using: &r)),
                let rook = Square(file: pawn.file + side, rank: Int.random(in: 0...2, using: &r))
            else { return nil }
            return [(k, "K"), (pawn, "P"), (rook, "R"), (kk, "k"), (Self.sq(&r, ranks: 0...2), "r")]
        } accept: { p, _ in
            Tablebase.outcome(p) == .win && Self.winningMoves(p, keep: .win) <= 3
        }
        out += find("lucena", .queen, seed: 8) { r in
            let file = Int.random(in: 1...6, using: &r)
            let pawn = Square(file: file, rank: 6)!, k = Square(file: file, rank: 7)!
            let side = Bool.random(using: &r) ? 1 : -1
            guard let kk = Square(file: file + side * 2, rank: Int.random(in: 5...7, using: &r)),
                let rook = Square(file: file + side, rank: Int.random(in: 0...3, using: &r))
            else { return nil }
            return [(k, "K"), (pawn, "P"), (rook, "R"), (kk, "k"), (Self.sq(&r, files: file == 1 ? 6...7 : 0...1, ranks: 0...4), "r")]
        } accept: { p, _ in
            Tablebase.outcome(p) == .win && Self.winningMoves(p, keep: .win) <= 3
        }
        out += find("philidor", .hold(10), seed: 9, solverWhite: false) { r in
            let file = Int.random(in: 2...5, using: &r)
            let pawn = Square(file: file, rank: 4)!
            let k = Square(file: file + Int.random(in: -1...1, using: &r), rank: Int.random(in: 4...5, using: &r))!
            let kk = Square(file: file + Int.random(in: -1...1, using: &r), rank: 7)!
            let rook = Square(file: Int.random(in: 0...7, using: &r), rank: 5)!
            return [(k, "K"), (pawn, "P"), (Self.sq(&r, ranks: 0...2), "R"), (kk, "k"), (rook, "r")]
        } accept: { p, _ in
            Tablebase.outcome(p) == .draw && Self.winningMoves(p, keep: .draw) <= 3
        }
        out += "}\n"
        try out.write(toFile: "Sources/Journeys/GoalStarts.swift", atomically: true, encoding: .utf8)
    }
}
