import Board
import Design
import Rules
import Testing

@testable import Board

@MainActor
@Suite("Check and mate")
struct CheckTests {
    private func square(_ name: String) -> Square {
        let letters = Array("abcdefgh")
        return Square(file: letters.firstIndex(of: name.first!)!, rank: Int(String(name.last!))! - 1)!
    }

    @Test("The checking piece is found, and a bishop's line runs from it to the king")
    func checkers() {
        let position = Position(fen: "r3k2r/pp3ppp/8/1B6/8/8/PP3PPP/R3K2R b KQkq - 1 1")!
        let king = square("e8")
        #expect(BoardView.checkers(of: king, in: position) == [square("b5")])
        #expect(BoardView.line(from: square("b5"), to: king, in: position) == ["b5", "c6", "d7", "e8"].map(square))
    }

    @Test("A knight's check is two squares, and a blocked line gives none")
    func shortAndBlocked() {
        let knight = Position(fen: "4k3/8/3N4/8/8/8/8/4K3 b - - 0 1")!
        #expect(BoardView.checkers(of: square("e8"), in: knight) == [square("d6")])
        #expect(BoardView.line(from: square("d6"), to: square("e8"), in: knight).count == 2)
        let blocked = Position(fen: "4k3/3p4/8/1B6/8/8/8/4K3 b - - 0 1")!
        #expect(BoardView.checkers(of: square("e8"), in: blocked).isEmpty)
    }

    @Test("A mate holds the king's square while it is shown, lets go for analysis, and the matte style hands the hold to the host")
    func holds() {
        let h = Harness()
        let mate = Position(fen: "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3")!
        var model = h.model
        model.position = mate
        model.checkSquare = square("e1")
        h.view.setModel(model, animated: false)
        let held = { h.view.stage.card.sublayers?.contains { $0.name == "mateHold" && $0.opacity > 0 } == true }
        #expect(held())
        h.view.mateShown = false
        #expect(!held())
        var marks: [CheckMark] = []
        h.view.onCheckMark = { marks.append($0) }
        h.view.checkStyle = .matte
        h.view.mateShown = true
        #expect(marks.last == .hold(dangerAtTop: false))
        #expect(!held())
        h.view.checkStyle = .squares
        #expect(marks.last == .clear)
        #expect(held())
    }

    @Test("A check that arrives from the opponent lights the line, as the player's own does")
    func arrivingCheck() throws {
        let h = Harness()
        let before = Position(fen: "4k3/r7/8/8/8/8/8/4K3 b - - 0 1")!
        var model = h.model
        model.position = before
        model.checkSquare = nil
        h.view.setModel(model, animated: false)
        let move = try #require(before.legalMoves().first { $0.from == square("a7") && $0.to == square("e7") })
        model.position = try #require(before.applying(move))
        model.checkSquare = square("e1")
        model.lastMove = move
        h.view.playArrivingMove(move, resulting: model)
        h.view.advance(by: 0.35)
        #expect(h.view.stage.card.sublayers?.filter { $0.name == "checkFlash" }.count == 7)
    }
}
