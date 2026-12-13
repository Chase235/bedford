import Foundation
import Review
import Rules
import Testing

@testable import Journeys

struct FactSheetTests {
    func sheet(_ fen: String, _ line: [String], win: (Double, Double)? = nil) throws -> FactSheet {
        let p = try #require(Position(fen: fen))
        return try #require(FactSheet(before: p, line: line.compactMap(Move.init(uci:)), winBefore: win?.0, winAfter: win?.1))
    }
    func sq(_ n: String) -> Square { Square(name: n)! }

    @Test func findsAKnightFork() throws {
        let s = try sheet("r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1", ["d5c7"])
        #expect(s.claims.contains(.check))
        #expect(s.claims.contains(.fork(
            attacker: PieceAt(.knight, .white, sq("c7"), .after),
            targets: [PieceAt(.rook, .black, sq("a8"), .after), PieceAt(.king, .black, sq("e8"), .after)])))
    }

    @Test func findsAPinOnTheKing() throws {
        let s = try sheet("4k3/4n3/8/8/8/8/8/R5K1 w - - 0 1", ["a1e1"])
        #expect(s.claims.contains(.pin(
            pinner: PieceAt(.rook, .white, sq("e1"), .after), pinned: PieceAt(.knight, .black, sq("e7"), .after),
            behind: PieceAt(.king, .black, sq("e8"), .after))))
    }

    @Test func noPinWhenTheBackPieceIsWorthLess() throws {
        let s = try sheet("4k3/8/4p3/8/4q3/8/8/R5K1 w - - 0 1", ["a1e1"])
        #expect(!s.claims.contains { if case .pin = $0 { true } else { false } })
    }

    @Test func findsCaptureAndUndefended() throws {
        let s = try sheet("4k3/8/8/3p4/4P3/8/8/4K2b w - - 0 1", ["e4d5"])
        #expect(s.claims.contains(.captures(PieceAt(.pawn, .black, sq("d5"), .before))))
        #expect(!s.claims.contains(.undefended(PieceAt(.bishop, .black, sq("h1"), .after))))
    }

    @Test func checksRunInOrder() throws {
        let s = try sheet("r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1", ["d5c7", "e8d7", "c7a8"], win: (55, 90))
        #expect(s.failure(Draft(cites: [.check], moves: ["d5d7"])) == .legalMoves)
        #expect(s.failure(Draft(cites: [.check], names: [PieceAt(.queen, .black, sq("a8"), .after)])) == .piecesInPlace)
        #expect(s.failure(Draft(cites: [.mate])) == .citedFacts)
        #expect(s.failure(Draft(cites: [.check], judgment: .level)) == .judgmentBand)
        #expect(s.failure(Draft(cites: [.check], judgment: .winning)) == nil)
        #expect(s.failure(Draft(cites: [.check], moves: ["d5c7", "e8d8"])) == .lineLength)
        #expect(s.failure(Draft(cites: [.check], moves: ["d5c7", "e8d7", "c7a8", "d7c6"])) == .lineLength)
        #expect(s.failure(Draft(cites: [.check], moves: ["d5c7", "e8d7", "c7a8"])) == nil)
    }

    @Test func noJudgmentWithoutAScore() throws {
        let s = try sheet("r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1", ["d5c7"])
        #expect(s.failure(Draft(cites: [.check], judgment: .winning)) == .judgmentBand)
    }

    @Test func failedProposalFallsBackToPlain() throws {
        let s = try sheet("r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1", ["d5c7"])
        let bad = Draft(cites: [.check], names: [PieceAt(.queen, .white, sq("d5"), .before)])
        #expect(s.vetted(bad) == s.plain(.check))
    }

    @Test func middleBandsGetNoWord() {
        #expect(Judgment.allCases.filter { $0 != .mistake && $0 != .blunder }.allSatisfy { !$0.holds(before: 70, after: 70) })
    }

    @Test func themeNamesMatchLichess() {
        #expect(ThemeNames.inSentence("backRankMate") == "back rank mate")
        #expect(ThemeNames.inSentence("anastasiaMate") == "Anastasia's mate")
        #expect(ThemeNames.inSentence("mateIn2") == "mate in 2")
        #expect(ThemeNames.title("crushing") == nil)
    }

    @Test func winChanceMatchesLichess() {
        #expect(Judgment.winChance(centipawns: 0) == 50)
        #expect(abs(Judgment.winChance(centipawns: 300) - 75.1) < 0.2)
    }

    @Test func everyPlainDraftPassesOnBundledPuzzles() throws {
        let set = try PuzzleSet.bundled()
        var sheets = 0, forkTagged = 0, forkFound = 0
        for entry in set.entries {
            let puzzle = try set.puzzle(entry)
            let moves = puzzle.record.moves.map(\.move)
            guard let solving = puzzle.record.start.applying(moves[0]),
                let s = FactSheet(before: solving, line: Array(moves.dropFirst()), themes: puzzle.themes)
            else { continue }
            sheets += 1
            for claim in s.claims { #expect(s.failure(s.plain(claim)) == nil, "\(entry.id) \(claim)") }
            if puzzle.themes.contains("fork") {
                forkTagged += 1
                let deep = puzzle.record.moves.indices.dropFirst().filter { $0 % 2 == 1 }.contains { i in
                    var p = puzzle.record.start
                    for m in moves[..<i] { p = p.applying(m)! }
                    return FactSheet(before: p, line: Array(moves[i...]))!.claims.contains { if case .fork = $0 { true } else { false } }
                }
                forkFound += deep ? 1 : 0
            }
        }
        #expect(sheets == set.entries.count)
        #expect(Double(forkFound) / Double(forkTagged) > 0.8)
    }
}
