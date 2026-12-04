import Game
import Rules
import Testing

@Suite("Local game")
struct LocalGameTests {
    @Test("A whole short game is played to checkmate", arguments: [GameKind.correspondence, .realTime, .local])
    func foolsMate(kind: GameKind) async throws {
        let game = LocalGame(start: .start, playerSide: .white, kind: kind)
        let seen = Collector(game.snapshots)
        let first = await seen.next()
        #expect(first.kind == kind)
        #expect(first.isAbortable)

        for text in ["f2f3", "e7e5", "g2g4", "d8h4"] {
            try await game.place(mv(text))
            if kind == .correspondence {
                let placed = await seen.next { $0.sendState == .placed }
                #expect(placed.placedMove == mv(text))
                try await game.send()
            }
            await seen.next { $0.sendState == .sending }
        }
        let over = await seen.next { $0.result != nil }
        #expect(over.result == GameResult(outcome: .win(.black), reason: .checkmate))
        #expect(over.result?.statusLine == "Checkmate. Black wins.")
        #expect(over.moves.count == 4)
        #expect(over.sendState == .none)
        #expect(!over.isAbortable)
        await #expect(throws: GameError.gameOver) { try await game.place(mv("a2a3")) }
    }

    @Test("Stalemate ends the game as a draw")
    func stalemate() async throws {
        let start = Position(fen: "7k/8/6K1/8/8/8/8/5Q2 w - - 0 1")!
        let game = LocalGame(start: start, playerSide: .white, kind: .realTime)
        let seen = Collector(game.snapshots)
        await seen.next()
        try await game.place(mv("f1f7"))
        let over = await seen.next { $0.result != nil }
        #expect(over.result == GameResult(outcome: .draw, reason: .stalemate))
        #expect(over.result?.statusLine == "Stalemate. Draw.")
    }

    @Test("Resignation, an agreed draw and an abort end the game")
    func otherEndings() async throws {
        let resigned = LocalGame()
        let a = Collector(resigned.snapshots)
        await a.next()
        try await resigned.place(mv("e2e4"))
        try await resigned.resign()
        let r = await a.next { $0.result != nil }
        #expect(r.result == GameResult(outcome: .win(.black), reason: .resignation))

        let drawn = LocalGame()
        let b = Collector(drawn.snapshots)
        await b.next()
        try await drawn.place(mv("e2e4"))
        try await drawn.place(mv("e7e5"))
        try await drawn.offerDraw()
        let offered = await b.next { $0.offers.drawOfferedBy != nil }
        #expect(offered.offers.drawOfferedBy == .white)
        try await drawn.answerOffer(.draw, accept: true)
        let d = await b.next { $0.result != nil }
        #expect(d.result == GameResult(outcome: .draw, reason: .agreement))

        let declined = LocalGame()
        let c = Collector(declined.snapshots)
        await c.next()
        try await declined.offerDraw()
        try await declined.answerOffer(.draw, accept: false)
        let kept = await c.next { $0.offers.drawOfferedBy == nil }
        #expect(kept.result == nil)
        await #expect(throws: GameError.nothingPlaced) { try await declined.answerOffer(.draw, accept: true) }

        let aborted = LocalGame()
        let e = Collector(aborted.snapshots)
        await e.next()
        try await aborted.abort()
        let x = await e.next { $0.result != nil }
        #expect(x.result == GameResult(outcome: .aborted, reason: .aborted))
        #expect(x.result?.statusLine == "Game aborted.")

        let late = LocalGame()
        try await late.place(mv("e2e4"))
        try await late.place(mv("e7e5"))
        await #expect(throws: GameError.notAvailable) { try await late.abort() }
    }

    @Test("A local takeback takes the last move back at once")
    func takeback() async throws {
        let game = LocalGame()
        let seen = Collector(game.snapshots)
        await seen.next()
        try await game.place(mv("e2e4"))
        try await game.askTakeback()
        let back = await seen.next { $0.moves.isEmpty }
        #expect(back.positions.count == 1)
        await #expect(throws: GameError.nothingPlaced) { try await game.askTakeback() }
    }

    @Test("Moves that are not legal are turned away and the game is closed by close")
    func turnedAway() async throws {
        let game = LocalGame()
        let seen = Collector(game.snapshots)
        await seen.next()
        await #expect(throws: GameError.illegalMove) { try await game.place(mv("e2e5")) }
        await #expect(throws: GameError.nothingPlaced) { try await game.send() }
        try await game.place(mv("e2e4"))
        try await game.place(mv("e7e5"))
        await game.close()
        #expect(await seen.waitForEnd())
        await #expect(throws: GameError.notAvailable) { try await game.place(mv("g1f3")) }
    }

    @Test("A local correspondence move waits for send and can be taken back")
    func placedWaits() async throws {
        let game = LocalGame(start: .start, playerSide: .white, kind: .correspondence)
        let seen = Collector(game.snapshots)
        await seen.next()
        try await game.place(mv("e2e4"))
        let placed = await seen.next { $0.sendState == .placed }
        #expect(placed.positions.count == 2)
        await game.takeBack()
        let back = await seen.next { $0.sendState == .none }
        #expect(back.positions.count == 1)
        #expect(back.placedMove == nil)
        let before = seen.all.count
        await game.premove(mv("e2e4"))
        try await game.place(mv("d2d4"))
        let after = await seen.next { $0.sendState == .placed }
        #expect(after.premove == nil)
        #expect(seen.all.count == before + 1)
    }

    @Test("Repetition, the fifty-move rule and insufficient material end a local game", arguments: [GameKind.local, .realTime])
    func automaticDraws(kind: GameKind) async throws {
        let repeated = LocalGame(start: .start, playerSide: .white, kind: kind)
        let a = Collector(repeated.snapshots)
        for text in "g1f3 g8f6 f3g1 f6g8 g1f3 g8f6 f3g1 f6g8".split(separator: " ") {
            try await repeated.place(mv(String(text)))
        }
        let rep = await a.next { $0.result != nil }
        #expect(rep.result == GameResult(outcome: .draw, reason: .repetition))
        #expect(rep.moves.count == 8)

        let fifty = LocalGame(start: Position(fen: "8/8/4k3/8/8/4K3/8/7R w - - 99 80")!, playerSide: .white, kind: kind)
        let b = Collector(fifty.snapshots)
        try await fifty.place(mv("h1h2"))
        let rule = await b.next { $0.result != nil }
        #expect(rule.result == GameResult(outcome: .draw, reason: .fiftyMoveRule))
        await #expect(throws: GameError.gameOver) { try await fifty.place(mv("e6d6")) }

        let bare = LocalGame(start: Position(fen: "8/8/4k3/8/8/3rK3/8/8 w - - 0 1")!, playerSide: .white, kind: kind)
        let c = Collector(bare.snapshots)
        try await bare.place(mv("e3d3"))
        let thin = await c.next { $0.result != nil }
        #expect(thin.result == GameResult(outcome: .draw, reason: .insufficientMaterial))
        #expect(thin.sendState == .none)
    }

    @Test("A game that is still going on has no automatic draw")
    func noEarlyDraw() async throws {
        let game = LocalGame()
        let seen = Collector(game.snapshots)
        for text in "g1f3 g8f6 f3g1 f6g8 g1f3 g8f6 f3g1".split(separator: " ") {
            try await game.place(mv(String(text)))
        }
        let last = await seen.next { $0.moves.count == 7 }
        #expect(last.result == nil)
    }
}
