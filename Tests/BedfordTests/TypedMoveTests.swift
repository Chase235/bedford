import Foundation
import Rules
import Testing

@testable import BedfordApp

@Suite("Typed moves")
struct TypedMoveTests {
    private func match(_ text: String, _ san: String = "") -> TypedMoveState {
        TypedMove.match(text, in: position(san))
    }

    private func match(_ text: String, fen: String) -> TypedMoveState {
        TypedMove.match(text, in: Position(fen: fen)!)
    }

    @Test("A pawn move is unique once its square is typed, and a file alone lists the pawns that can go there")
    func pawns() {
        #expect(match("e4").unique?.uci == "e2e4")
        #expect(match("e3").unique?.uci == "e2e3")
        let file = match("e")
        #expect(file.unique == nil)
        #expect(Set(file.sans) == ["e3", "e4"])
        #expect(match("e5").matches.isEmpty)
        #expect(match("e5").statusLine == "No legal move starts with e5. Delete edits it.")
    }

    @Test("A piece move names the piece, and the letter alone lists every move of that kind")
    func pieces() {
        #expect(match("Nf3").unique?.uci == "g1f3")
        let knights = match("N")
        #expect(Set(knights.sans) == ["Na3", "Nc3", "Nf3", "Nh3"])
        #expect(knights.unique == nil)
        #expect(match("Nf").unique?.uci == "g1f3")
        #expect(match("Bc4", "e4 e5").unique?.uci == "f1c4")
    }

    @Test("A capture is typed with or without the x")
    func captures() {
        let line = "e4 d5"
        #expect(match("exd5", line).unique?.uci == "e4d5")
        #expect(match("ed5", line).unique?.uci == "e4d5")
        #expect(match("e4d5", line).unique?.uci == "e4d5")
        #expect(match("Nxe5", "e4 e5 Nf3 Nc6").unique?.uci == "f3e5")
        #expect(match("Ne5", "e4 e5 Nf3 Nc6").unique?.uci == "f3e5")
        #expect(match("exd6", "e4 a6 e5 d5").unique?.uci == "e5d6")
    }

    @Test("Castling is typed with letters or zeros, and the short form wins over the long form it begins")
    func castling() {
        let both = "e4 e5 Nf3 Nc6 Bc4 Bc5 Nc3 Nf6 d3 d6 Be3 Be6 Qd2 Qd7"
        let open = match("O-O", both)
        #expect(open.unique?.uci == "e1g1")
        #expect(open.matches.count == 2)
        #expect(match("O-O-O", both).unique?.uci == "e1c1")
        #expect(match("0-0", both).unique?.uci == "e1g1")
        #expect(match("O", both).unique == nil)
        #expect(match("O", both).matches.count == 2)
        let shortOnly = "e4 e5 Nf3 Nc6 Bc4 Bc5"
        #expect(match("O-O", shortOnly).unique?.uci == "e1g1")
        #expect(match("O-O-O", shortOnly).matches.isEmpty)
        #expect(match("e1g1", both).unique?.uci == "e1g1")
    }

    @Test("A promotion needs its piece, in any of the usual forms")
    func promotion() {
        let fen = "8/4P1k1/8/8/8/8/8/4K3 w - - 0 1"
        let bare = match("e8", fen: fen)
        #expect(bare.matches.count == 4)
        #expect(bare.unique == nil)
        #expect(match("e8Q", fen: fen).unique?.promotion == .queen)
        #expect(match("e8=N", fen: fen).unique?.promotion == .knight)
        #expect(match("e8q", fen: fen).unique?.promotion == .queen)
        #expect(match("e7e8r", fen: fen).unique?.promotion == .rook)
        #expect(match("e7e8", fen: fen).matches.count == 4)
        #expect(match("e7e8", fen: fen).unique == nil)
    }

    @Test("Two pieces that can go to one square are ambiguous until a file or rank is typed")
    func ambiguity() {
        let fen = "4k3/8/8/8/8/8/8/1N2KN2 w - - 0 1"
        let both = match("Nd2", fen: fen)
        #expect(Set(both.sans) == ["Nbd2", "Nfd2"])
        #expect(both.unique == nil)
        #expect(both.statusLine.hasPrefix("Nd2. 2 moves match: "))
        #expect(match("Nbd2", fen: fen).unique?.uci == "b1d2")
        #expect(match("Nfd2", fen: fen).unique?.uci == "f1d2")
        #expect(match("Nxd2", fen: fen).matches.count == 2)

        let rooks = "4k3/8/8/8/R6R/8/8/4K3 w - - 0 1"
        #expect(match("Rd4", fen: rooks).unique == nil)
        #expect(match("Rad4", fen: rooks).unique?.uci == "a4d4")
        #expect(match("a4d4", fen: rooks).unique?.uci == "a4d4")
    }

    @Test("Spaces, check marks and mate marks are ignored, and an empty entry matches nothing")
    func tolerance() {
        #expect(match(" N f3 ").unique?.uci == "g1f3")
        #expect(match("Nf3+").unique?.uci == "g1f3")
        #expect(match("").matches.isEmpty)
        #expect(match("").isEmpty)
    }
}
