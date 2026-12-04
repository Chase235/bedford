import Testing

@testable import Rules

private func perft(_ position: Position, depth: Int) -> Int {
    let moves = position.legalMoves()
    if depth == 1 { return moves.count }
    return moves.reduce(0) { total, move in total + perft(position.applying(move)!, depth: depth - 1) }
}

private let kiwipete = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"

private let lichessLine = [
    "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "d7d6",
    "c2c3", "e8g8", "h2h3",
]

private func replay(_ line: [String], castlingAsRookTarget: Bool) -> Position {
    var position = Position.start
    for text in line {
        var spelled = text
        if castlingAsRookTarget, text == "e1g1" { spelled = "e1h1" }
        if castlingAsRookTarget, text == "e8g8" { spelled = "e8h8" }
        let move = UCI.normalize(spelled, in: position)
        #expect(move != nil, "\(spelled) did not normalize")
        position = position.applying(move!)!
    }
    return position
}

@Suite struct PerftTests {
    @Test(arguments: [(1, 20), (2, 400), (3, 8902), (4, 197_281)])
    func startPosition(depth: Int, nodes: Int) {
        #expect(perft(.start, depth: depth) == nodes)
    }

    @Test(arguments: [(1, 48), (2, 2039), (3, 97_862)])
    func kiwipeteCounts(depth: Int, nodes: Int) {
        #expect(perft(Position(fen: kiwipete)!, depth: depth) == nodes)
    }
}

@Suite struct LichessLineTests {
    static let finalFEN = "r1bq1rk1/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N1P/PP1P1PP1/RNBQR1K1 b - - 0 9"

    @Test func replaysWithTwoSquareCastling() {
        #expect(replay(lichessLine, castlingAsRookTarget: false).fen == Self.finalFEN)
    }

    @Test func replaysWithKingOntoRookCastling() {
        #expect(replay(lichessLine, castlingAsRookTarget: true).fen == Self.finalFEN)
    }

    @Test func sanOfTheLine() {
        var position = Position.start
        var sans: [String] = []
        for text in lichessLine {
            let move = UCI.normalize(text, in: position)!
            sans.append(position.san(for: move))
            position = position.applying(move)!
        }
        #expect(sans.joined(separator: " ") == "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 d6 c3 O-O h3")
    }

    @Test func castlingMoveNamesTheRook() {
        let position = replay(Array(lichessLine.prefix(8)), castlingAsRookTarget: false)
        let castle = UCI.normalize("e1h1", in: position)!
        #expect(castle.uci == "e1g1")
        let rook = position.castlingRookMove(for: castle)
        #expect(rook?.from == Square(name: "h1"))
        #expect(rook?.to == Square(name: "f1"))
    }
}

@Suite struct SpecialMoveTests {
    private let beforePromotion = "8/P7/8/8/8/8/8/k6K w - - 0 1"

    @Test func promotionWithoutLetterIsAQueen() {
        let position = Position(fen: beforePromotion)!
        let move = UCI.normalize("a7a8", in: position)
        #expect(move?.promotion == .queen)
        #expect(position.applying(move!)?.fen == "Q7/8/8/8/8/8/8/k6K b - - 0 1")
    }

    @Test func promotionWithLetterKeepsIt() {
        let position = Position(fen: beforePromotion)!
        let move = UCI.normalize("a7a8n", in: position)
        #expect(move?.promotion == .knight)
        #expect(position.piece(at: move!.from)?.kind == .pawn)
        #expect(position.applying(move!)?.piece(at: Square(name: "a8")!) == Piece(kind: .knight, side: .white))
    }

    @Test func enPassantFENAndCapturedSquare() {
        var position = Position.start
        for text in ["e2e4", "a7a6", "e4e5", "d7d5"] {
            position = position.applying(UCI.normalize(text, in: position)!)!
        }
        let capture = UCI.normalize("e5d6", in: position)!
        #expect(position.capturedSquare(for: capture) == Square(name: "d5"))
        #expect(position.applying(capture)?.fen == "rnbqkbnr/1pp1pppp/p2P4/8/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 3")
    }

    @Test func illegalMoveIsRefused() {
        #expect(Position.start.applying(Move(uci: "e2e5")!) == nil)
        #expect(UCI.normalize("e2e5", in: .start) == nil)
    }

    @Test func fenOfNothingIsNil() {
        #expect(Position(fen: "8/8/8/8/8/8/8/8 w - - 0 1") == nil)
        #expect(Position(fen: "nonsense") == nil)
    }

    @Test func squaresRoundTrip() {
        #expect(Square.all.count == 64)
        #expect(Square.all.allSatisfy { Square(name: $0.name) == $0 })
        #expect(Square(name: "i9") == nil)
    }
}

@Suite struct PositionKeyTests {
    @Test func sameKeyByTwoMoveOrders() {
        func play(_ sans: [String]) -> Position {
            var position = Position.start
            for san in sans { position = position.applying(position.move(san: san)!)! }
            return position
        }
        let a = play(["Nf3", "Nf6", "Nc3", "Nc6"])
        let b = play(["Nc3", "Nc6", "Nf3", "Nf6"])
        #expect(a.key == b.key)
    }

    @Test func differentCastlingRightsDiffer() {
        let both = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")!
        let fewer = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w Qkq - 0 1")!
        #expect(both.key != fewer.key)
    }

    @Test func counterIsIgnored() {
        let a = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")!
        let b = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 12 40")!
        #expect(a.key == b.key)
    }

    @Test func enPassantCountsOnlyWhenACaptureIsLegal() {
        let noCapture = Position(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")!
        let plain = Position(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")!
        #expect(noCapture.key == plain.key)
        let capturable = Position(fen: "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 3")!
        let without = Position(fen: "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 3")!
        #expect(capturable.key != without.key)
    }

    @Test func sideToMoveDiffers() {
        let white = Position(fen: "4k3/8/8/8/8/8/8/4K3 w - - 0 1")!
        let black = Position(fen: "4k3/8/8/8/8/8/8/4K3 b - - 0 1")!
        #expect(white.key != black.key)
    }
}

@Suite struct PGNTests {
    static let text = """
        [Event "Test"]
        [Site "?"]
        [Date "2026.11.28"]
        [Round "1"]
        [White "A"]
        [Black "B"]
        [Result "*"]

        1. e4 { [%eval 0.3] [%clk 0:10:00] } 1... e5 { [%clk 0:09:58] } 2. Nf3 { a plain remark } Nc6 { [%eval #3] } *
        """

    @Test func readsClockEvaluationAndComment() throws {
        let records = try PGN.parse(Self.text)
        #expect(records.count == 1)
        let moves = records[0].moves
        #expect(moves.map(\.san) == ["e4", "e5", "Nf3", "Nc6"])
        #expect(moves[0].clock == .seconds(600))
        #expect(moves[0].evaluation == "0.3")
        #expect(moves[1].clock == .seconds(598))
        #expect(moves[1].evaluation == nil)
        #expect(moves[2].clock == nil)
        #expect(moves[2].comment == "a plain remark")
        #expect(moves[3].evaluation == "#3")
        #expect(records[0].positions.count == 5)
        #expect(records[0].tags["White"] == "A")
    }

    @Test func writeThenParseKeepsTheFields() throws {
        let records = try PGN.parse(Self.text)
        let again = try PGN.parse(PGN.write(records))
        #expect(again.map(\.moves) == records.map(\.moves))
        #expect(again.map(\.tags) == records.map(\.tags))
    }
}
