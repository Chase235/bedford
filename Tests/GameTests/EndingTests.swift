import Game
import Rules
import Testing

private struct Ending: Sendable, CustomTestStringConvertible {
    var name: String
    var moves: String
    var status: String
    var winner: String?
    var fen = "startpos"
    var outcome: GameOutcome
    var reason: EndReason
    var line: String
    var lands: Bool

    var testDescription: String { name }
}

private let fools = "f2f3 e7e5 g2g4 d8h4"
private let loyd = "e2e3 a7a5 d1h5 a8a6 h5a5 h7h5 h2h4 a6h6 a5c7 f7f6 c7d7 e8f7 d7b7 d8d3 b7b8 d3h7 b8c8 f7g6 c8e6"

private let endings: [Ending] = [
    Ending(name: "checkmate", moves: fools, status: "mate", winner: "black", outcome: .win(.black),
           reason: .checkmate, line: "Checkmate. Black wins.", lands: true),
    Ending(name: "resignation", moves: "e2e4", status: "resign", winner: "white", outcome: .win(.white),
           reason: .resignation, line: "Black resigned. White wins.", lands: false),
    Ending(name: "resignation by white", moves: "e2e4 e7e5", status: "resign", winner: "black", outcome: .win(.black),
           reason: .resignation, line: "White resigned. Black wins.", lands: false),
    Ending(name: "time", moves: "e2e4 e7e5", status: "outoftime", winner: "white", outcome: .win(.white),
           reason: .time, line: "White wins on time.", lands: false),
    Ending(name: "timeout", moves: "e2e4 e7e5", status: "timeout", winner: "black", outcome: .win(.black),
           reason: .time, line: "Black wins on time.", lands: false),
    Ending(name: "flag with nothing to mate with", moves: "e2e4 e7e5", status: "outoftime", outcome: .draw,
           reason: .time, line: "Draw by insufficient material.", lands: false),
    Ending(name: "agreement", moves: "e2e4 e7e5", status: "draw", outcome: .draw,
           reason: .agreement, line: "Draw by agreement.", lands: false),
    Ending(name: "stalemate", moves: loyd, status: "stalemate", outcome: .draw,
           reason: .stalemate, line: "Stalemate. Draw.", lands: true),
    Ending(name: "repetition", moves: "g1f3 g8f6 f3g1 f6g8 g1f3 g8f6 f3g1 f6g8", status: "draw", outcome: .draw,
           reason: .repetition, line: "Draw by repetition.", lands: true),
    Ending(name: "fifty-move rule", moves: "h1h2", status: "draw", fen: "8/8/4k3/8/8/4K3/8/7R w - - 99 80", outcome: .draw,
           reason: .fiftyMoveRule, line: "Draw by the fifty-move rule.", lands: true),
    Ending(name: "insufficient material", moves: "e3d3", status: "draw", fen: "8/8/4k3/8/8/4K3/8/8 w - - 0 1",
           outcome: .draw, reason: .insufficientMaterial, line: "Draw by insufficient material.", lands: true),
    Ending(name: "aborted before a move", moves: "", status: "aborted", outcome: .aborted,
           reason: .aborted, line: "Game aborted.", lands: false),
    Ending(name: "aborted after one move", moves: "e2e4", status: "aborted", outcome: .aborted,
           reason: .aborted, line: "Game aborted.", lands: false),
    Ending(name: "never started", moves: "", status: "noStart", outcome: .aborted,
           reason: .aborted, line: "Game aborted.", lands: false),
]

@Suite("Endings")
struct EndingTests {
    @Test("Each ending in the table of endings maps from the stream's status and winner", arguments: endings)
    fileprivate func streamEnding(_ ending: Ending) async throws {
        let r = rig()
        r.wire.feed(Lines.full(ending.moves, status: ending.status, winner: ending.winner, fen: ending.fen))
        let snap = await r.seen.next()
        let result = try #require(snap.result)
        #expect(result == GameResult(outcome: ending.outcome, reason: ending.reason))
        #expect(result.statusLine == ending.line)
        #expect(result.reason.landsLastMove == ending.lands)
        #expect(!snap.isAbortable)
        await r.game.close()
    }

    @Test("An ending that arrives on a state after the game began is mapped the same way")
    func endingOnState() async throws {
        let r = rig()
        r.wire.feed(Lines.full("f2f3 e7e5 g2g4"))
        let live = await r.seen.next()
        #expect(live.result == nil)
        r.wire.feed(Lines.state(fools, status: "mate", winner: "black"))
        let over = await r.seen.next { $0.result != nil }
        #expect(over.result?.statusLine == "Checkmate. Black wins.")
        #expect(over.lastMove == mv("d8h4"))
        #expect(over.sendState == .none)
        await r.game.close()
    }

    @Test("A game that ends with a win and no named winner or an odd status still reads")
    func oddStatus() async throws {
        let r = rig()
        r.wire.feed(Lines.full("e2e4", status: "cheat", winner: "white"))
        let snap = await r.seen.next()
        #expect(snap.result == GameResult(outcome: .win(.white), reason: .other))
        #expect(snap.result?.statusLine == "White wins.")
        await r.game.close()
    }
}
