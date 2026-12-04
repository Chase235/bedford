import Testing

@testable import Rules

@Suite("The squares of a finished move")
struct LastMoveSquaresTests {
    private func squares(_ text: String, _ fen: String) throws -> (from: String, to: String) {
        let position = try #require(Position(fen: fen))
        let found = try #require(UCI.squares(of: text, after: position))
        return (found.from.name, found.to.name)
    }

    @Test("White castling short reads the same as the king's step and as the king onto its rook", arguments: ["e1g1", "e1h1"])
    func whiteShort(text: String) throws {
        let found = try squares(text, "r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1 b kq - 5 5")
        #expect(found == ("e1", "g1"))
    }

    @Test("Black castling short", arguments: ["e8g8", "e8h8"])
    func blackShort(text: String) throws {
        let found = try squares(text, "r1bq1rk1/pppp1ppp/2n2n2/2b1p3/2B1P3/2N2N2/PPPP1PPP/R1BQ1RK1 w - - 7 6")
        #expect(found == ("e8", "g8"))
    }

    @Test("White castling long", arguments: ["e1c1", "e1a1"])
    func whiteLong(text: String) throws {
        let found = try squares(text, "r3k2r/8/8/8/8/8/8/2KR3R b kq - 1 1")
        #expect(found == ("e1", "c1"))
    }

    @Test("Black castling long", arguments: ["e8c8", "e8a8"])
    func blackLong(text: String) throws {
        let found = try squares(text, "2kr3r/8/8/8/8/8/8/R3K2R w KQ - 1 2")
        #expect(found == ("e8", "c8"))
    }

    @Test("A plain king step, a pawn push and a promotion read as written")
    func ordinary() throws {
        #expect(try squares("e1d1", "4k3/8/8/8/8/8/8/R2K4 b - - 0 1") == ("e1", "d1"))
        #expect(try squares("e2e4", "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1") == ("e2", "e4"))
        #expect(try squares("a7a8q", "Q3k3/8/8/8/8/8/8/4K3 b - - 0 1") == ("a7", "a8"))
    }

    @Test("A rook that moves from the king's file to the corner beside its own king is not a castle")
    func rookMoveIsNotACastle() throws {
        #expect(try squares("e1h1", "6k1/8/8/8/8/8/8/5RKR b - - 0 1") == ("e1", "h1"))
    }

    @Test("Text that is not a move gives nothing")
    func notAMove() {
        #expect(UCI.squares(of: "", after: .start) == nil)
        #expect(UCI.squares(of: "zz", after: .start) == nil)
    }
}
