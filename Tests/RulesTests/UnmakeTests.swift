import Testing

@testable import Rules

@Suite("The position before the last move")
struct UnmakeTests {
    private func play(_ sans: [String], from start: Position = .start) throws -> [Position] {
        var line = [start]
        for san in sans {
            let position = line.last!
            let move = try #require(position.move(san: san), "\(san) is not legal")
            line.append(try #require(position.applying(move)))
        }
        return line
    }

    private func same(_ a: Position?, _ b: Position) -> Bool {
        a?.pieces == b.pieces && a?.sideToMove == b.sideToMove
    }

    @Test("A quiet piece move goes back without the game")
    func quiet() throws {
        let line = try play(["e4", "e5", "Nf3", "Nc6"])
        #expect(same(Unmake.before(line[4], lastMove: "b8c6"), line[3]))
        #expect(same(Unmake.before(line[3], lastMove: "g1f3"), line[2]))
    }

    @Test("A pawn push and a double step go back")
    func pawns() throws {
        let line = try play(["e4", "e5", "d3"])
        #expect(same(Unmake.before(line[3], lastMove: "d2d3"), line[2]))
        #expect(same(Unmake.before(line[1], lastMove: "e2e4"), line[0]))
    }

    @Test("Castling goes back with its rook, written either way", arguments: ["e1g1", "e1h1"])
    func castling(text: String) throws {
        let line = try play(["e4", "e5", "Nf3", "Nc6", "Bc4", "Bc5", "O-O"])
        #expect(same(Unmake.before(line[7], lastMove: text), line[6]))
    }

    @Test("A promotion that took nothing goes back to a pawn")
    func promotion() throws {
        let after = try #require(Position(fen: "1Q5k/8/8/8/8/8/8/K7 b - - 0 40"))
        let before = Unmake.before(after, lastMove: "b7b8q")
        #expect(before?.piece(at: Square(name: "b7")!) == Piece(kind: .pawn, side: .white))
        #expect(before?.piece(at: Square(name: "b8")!) == nil && before?.sideToMove == .white)
    }

    @Test("A capture cannot be read back from the position alone")
    func captureAlone() throws {
        let line = try play(["e4", "d5", "exd5"])
        #expect(Unmake.before(line[3], lastMove: "e4d5") == nil)
        let knight = try play(["e4", "d5", "Nc3", "d4", "Nb5", "c6", "Nxd4"])
        #expect(Unmake.before(knight[7], lastMove: "b5d4") == nil, "a halfmove clock of zero after a piece move is a capture")
    }

    @Test("A capture is found from the moves Lichess sends, three plies short")
    func captureFromDelayedMoves() throws {
        let sans = ["e4", "d5", "exd5", "Qxd5", "Nc3", "Qa5", "d4", "c6", "Nf3", "Bg4", "Bf4", "e6", "h3", "Bxf3"]
        let line = try play(sans)
        let found = Unmake.before(line[14], lastMove: "g4f3", start: .start, sans: Array(sans.prefix(11)))
        #expect(same(found, line[13]))
        #expect(found?.piece(at: Square(name: "f3")!) == Piece(kind: .knight, side: .white))
    }

    @Test("En passant is found when every move is sent, as for a short game")
    func enPassant() throws {
        let sans = ["e4", "Nf6", "e5", "d5", "exd6"]
        let line = try play(sans)
        let found = Unmake.before(line[5], lastMove: "e5d6", start: .start, sans: sans)
        #expect(same(found, line[4]))
        #expect(found?.piece(at: Square(name: "d5")!) == Piece(kind: .pawn, side: .black))
    }

    @Test("Moves that do not lead to the position give nothing")
    func wrongMoves() throws {
        let line = try play(["e4", "d5", "exd5"])
        #expect(Unmake.before(line[3], lastMove: "e4d5", start: .start, sans: ["d4", "e5", "Nf3"]) == nil)
        #expect(Unmake.before(line[3], lastMove: "e4d5", start: .start, sans: ["Ke2"]) == nil)
    }
}
