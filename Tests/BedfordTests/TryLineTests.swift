import FairPlay
import Foundation
import Game
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("Trying a line")
struct TryLineTests {
    private func sentMoves(_ harness: Harness) -> [String] {
        harness.transport.requests.filter { $0.hasPrefix("POST") && $0.contains("/move/") }
    }

    /// Opens the demo's correspondence game, where it is White's move, and sets down each move in turn.
    private func tryMoves(_ ucis: [String], in harness: Harness, game: String = "dm1lowtm") async throws {
        let model = harness.model
        if model.play?.gameID != game {
            #expect(await model.openGame(id: game))
            #expect(await eventually { model.play?.plyCount == 14 })
        }
        for uci in ucis {
            let before = model.play?.tried?.count ?? (model.play?.board.placedMove == nil ? 0 : 1)
            await model.place(try #require(Move(uci: uci)))
            #expect(await eventually {
                (model.play?.tried?.count ?? (model.play?.board.placedMove == nil ? 0 : 1)) == before + 1
            })
        }
    }

    @Test("The words name the one move Return sends")
    func words() {
        let start = Position.start
        let e4 = start.move(san: "e4")!
        let after = start.applying(e4)!
        let e5 = after.move(san: "e5")!
        #expect(TryLineWords.numbered(e4, in: start) == "1. e4")
        #expect(TryLineWords.numbered(e5, in: after) == "1... e5")
        #expect(TryLineWords.status(count: 3, sends: "12. Nf3") == "3 beta moves. Return sends 12. Nf3. Escape clears them.")
        #expect(TryLineWords.status(count: 2, sends: nil) == "2 beta moves. Escape clears them.")
        #expect(TryLineWords.status(count: 1, sends: "12. Nf3") == "1 beta move. Return sends 12. Nf3. Escape clears it.")
        #expect(TryLineWords.status(count: 0, sends: nil) == "Beta moves are not played. Escape clears them.")
        #expect(TryLineWords.how == "Move any piece to make a beta move. Only Return sends a move.")
        #expect(TryLineWords.cleared == "The game went another way, so the beta moves were cleared.")
        #expect(TryLineWords.status(count: 1, sends: nil) == "1 beta move. Escape clears it.")
    }

    @Test("A line is tried past a placed move, and nothing leaves the Mac")
    func triedPastPlaced() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        try await tryMoves(["d1d2"], in: harness)
        var play = try #require(model.play)
        #expect(play.tried == nil)
        #expect(play.statusLine == "Qd2 placed. Return sends, Escape takes it back.")
        #expect(play.board.triesLine)
        #expect(model.legalDestinations(from: Square(name: "b8")!).contains(Square(name: "d7")!))

        try await tryMoves(["b8d7", "e1c1"], in: harness)
        play = try #require(model.play)
        #expect(play.statusLine == "8. Qd2 is placed, with 2 beta moves after it. Return sends it. Escape takes back 8. Qd2 and clears the beta moves.")
        #expect(play.tried == TriedLineState(count: 3, cursor: 3, firstPly: 15, sends: "8. Qd2", stepped: false))
        #expect(play.board.triedMove?.uci == "e1c1")
        #expect(play.board.placedMove == nil && play.board.lastMove == nil)
        #expect(play.board.position.piece(at: Square(name: "c1")!)?.kind == .king)
        #expect(play.ply == 17 && play.plyCount == 17)
        #expect(play.moves.last?.white == "O-O-O" && play.moves.last?.whitePly == 17)
        #expect(play.actions.map(\.kind).contains(.send))
        #expect(play.actions.map(\.kind).contains(.clearLine))
        #expect(play.actions.map(\.kind).contains(.takeBackMove) == false)
        #expect(play.bottom.taken == model.play?.bottom.taken)
        #expect(sentMoves(harness).isEmpty)
    }

    @Test("Return sends only the first move, and the line goes on when the opponent plays its next move")
    func sendsOnlyTheFirst() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        try await tryMoves(["d1d2", "b8d7", "e1c1"], in: harness)
        #expect(model.command(.sendMove)?.isAvailable == true)
        await model.run(.sendMove)
        #expect(await eventually { model.play?.tried?.count == 2 && model.play?.tried?.firstPly == 16 })
        var play = try #require(model.play)
        #expect(play.statusLine == "2 beta moves. Escape clears them.")
        #expect(play.tried?.sends == nil)
        #expect(play.actions.map(\.kind).contains(.send) == false)
        #expect(model.command(.sendMove)?.isAvailable == false)
        #expect(sentMoves(harness) == ["POST /api/board/game/dm1lowtm/move/d1d2"])

        // The demo's reply is Nbd7, the line's next move, so the move after it stands placed and is not sent.
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { model.play?.tried == nil && model.play?.board.placedMove?.uci == "e1c1" })
        play = try #require(model.play)
        #expect(play.plyCount == 16)
        #expect(play.statusLine == "O-O-O placed. Return sends, Escape takes it back.")
        #expect(sentMoves(harness).count == 1)
    }

    @Test("When it is not the player's move the first tried move is the opponent's, and nothing can be sent")
    func opponentFirst() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        try await tryMoves(["d1d2"], in: harness)
        await model.perform(.send)
        #expect(await eventually { model.play?.plyCount == 15 && model.play?.board.placedMove == nil })
        #expect(model.play?.board.triesLine == true)

        await model.place(try #require(Move(uci: "h7h6")))
        #expect(await eventually { model.play?.tried?.count == 1 })
        await model.place(try #require(Move(uci: "e1c1")))
        #expect(await eventually { model.play?.tried?.count == 2 })
        let play = try #require(model.play)
        #expect(play.statusLine == "2 beta moves. Escape clears them.")
        #expect(play.actions.map(\.kind).contains(.send) == false)
        #expect(model.command(.sendMove)?.isAvailable == false)
        #expect(sentMoves(harness).count == 1)

        // The opponent plays another move, so the line is cleared and the status line says so once.
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { model.play?.plyCount == 16 })
        #expect(model.play?.tried == nil)
        #expect(model.play?.statusLine == TryLineWords.cleared)
        #expect(model.play?.board.triedMove == nil)
        model.flipBoard()
        #expect(model.play?.statusLine == TryLineWords.cleared)
        #expect(sentMoves(harness).count == 1)
    }

    @Test("Escape clears the whole line and takes the placed move back")
    func escapeClears() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        try await tryMoves(["d1d2", "b8d7", "e1c1"], in: harness)
        await model.clearTriedLine()
        #expect(await eventually { model.play?.tried == nil && model.play?.board.placedMove == nil })
        let play = try #require(model.play)
        #expect(play.statusLine == "Your move")
        #expect(play.plyCount == 14 && play.moves.count == 7)
        #expect(play.board.triedMove == nil)
        #expect(play.actions.map(\.kind).contains(.clearLine) == false)
        #expect(sentMoves(harness).isEmpty)
    }

    @Test("Left and Right walk the line, and Left from its first move shows the real position")
    func stepping() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play?.plyCount == 14 })
        let real = try #require(model.play?.board.position)
        try await tryMoves(["d1d2", "b8d7", "e1c1"], in: harness)

        await model.step(.back)
        #expect(model.play?.tried?.cursor == 2 && model.play?.board.triedMove?.uci == "b8d7")
        #expect(model.play?.tried?.stepped == true)
        #expect(model.command(.stepForward)?.isAvailable == true)
        await model.step(.back)
        #expect(model.play?.tried?.cursor == 1 && model.play?.board.triedMove?.uci == "d1d2")
        #expect(model.play?.board.lastMove != nil)
        await model.step(.back)
        var play = try #require(model.play)
        #expect(play.tried?.cursor == 0 && play.board.position == real)
        #expect(play.board.triedMove == nil && play.board.placedMove == nil)
        #expect(!play.isViewingEarlier && play.ply == 14)
        #expect(play.statusLine == "8. Qd2 is placed, with 2 beta moves after it. Return sends it. Escape takes back 8. Qd2 and clears the beta moves.")

        await model.step(.back)
        play = try #require(model.play)
        #expect(play.isViewingEarlier && play.ply == 13)
        #expect(play.tried?.count == 3 && play.moves.last?.white == "O-O-O")
        await model.step(.forward)
        #expect(model.play?.isViewingEarlier == false && model.play?.tried?.cursor == 0)
        await model.step(.forward)
        #expect(model.play?.tried?.cursor == 1)
        await model.step(.end)
        #expect(model.play?.tried?.cursor == 3 && model.play?.board.triedMove?.uci == "e1c1")

        // A move made from the middle of the line replaces what followed it.
        await model.step(.back)
        await model.step(.back)
        await model.place(try #require(Move(uci: "f8e7")))
        #expect(await eventually { model.play?.tried?.count == 2 && model.play?.tried?.cursor == 2 })
        #expect(model.play?.moves.last?.black == "Be7")
        #expect(sentMoves(harness).isEmpty)
    }

    @Test("The line is kept for its game while another game is open")
    func keptPerGame() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        try await tryMoves(["d1d2", "b8d7", "e1c1"], in: harness)
        #expect(await model.openGame(id: "dm2danve"))
        #expect(await eventually { model.play?.gameID == "dm2danve" })
        #expect(model.play?.tried == nil)
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play?.gameID == "dm1lowtm" && model.play?.tried?.count == 3 })
        #expect(await eventually {
            model.play?.statusLine == "8. Qd2 is placed, with 2 beta moves after it. Return sends it. Escape takes back 8. Qd2 and clears the beta moves."
        })
        await model.run(.sendMove)
        #expect(await eventually { model.play?.tried?.count == 2 })
        #expect(sentMoves(harness) == ["POST /api/board/game/dm1lowtm/move/d1d2"])
    }

    @Test("A real-time game never tries a line")
    func neverInRealTime() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(await model.openGame(id: "dm0rapid"))
        #expect(await eventually { model.play?.plyCount == 12 })
        #expect(model.play?.board.triesLine == false)
        #expect(model.command(.tryLine)?.isAvailable == false)
        await model.place(try #require(Move(uci: "d1d2")))
        #expect(await eventually { model.play?.plyCount == 13 })
        await model.place(try #require(Move(uci: "h7h6")))
        await settle()
        #expect(model.play?.tried == nil)
        #expect(sentMoves(harness).count == 1)
    }

    @Test("A game on this Mac tries a line once the command opens one, and the game's own moves stay as they were")
    func onThisMac() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(await model.openLocalGame())
        #expect(await eventually { model.play != nil })
        #expect(model.command(.tryLine)?.isAvailable == true)
        await model.run(.tryLine)
        #expect(model.play?.statusLine == "Beta moves are not played. Escape clears them.")
        #expect(model.command(.tryLine)?.isAvailable == false)
        await model.place(try #require(Move(uci: "e2e4")))
        await model.place(try #require(Move(uci: "e7e5")))
        var play = try #require(model.play)
        #expect(play.tried?.count == 2 && play.tried?.firstPly == 1 && play.tried?.sends == nil)
        #expect(play.statusLine == "2 beta moves. Escape clears them.")
        #expect(play.board.movableSide == .white)
        await model.perform(.clearLine)
        play = try #require(model.play)
        #expect(play.tried == nil && play.plyCount == 0 && play.moves.isEmpty)
        #expect(play.board.position == .start)
    }

    @Test("In correspondence the command says how, and changes nothing")
    func commandSaysHow() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play?.plyCount == 14 })
        await model.run(.tryLine)
        #expect(model.play?.statusLine == TryLineWords.how)
        #expect(model.play?.tried == nil)
    }

    @Test("The lock is told every position of the line, so a real-time game in the demo keeps refusing")
    func lineStandsInTheLock() async throws {
        let harness = Harness.make(policy: .position)
        let model = harness.model
        await model.start()
        await model.readListAndWait(.refresh)
        var line: [Position] = []
        for uci in ["d1d2", "b8d7", "e1c1"] {
            try await tryMoves([uci], in: harness)
            line.append(try #require(model.play?.board.position))
        }
        for tried in line {
            let finished = try GameRecord(tags: [:], start: tried, moves: [])
            #expect(await harness.lock.viewingPermit(for: finished, at: harness.now).refusal != nil)
        }
        await model.clearTriedLine()
        #expect(await eventually { model.play?.board.placedMove == nil && model.play?.tried == nil })
        #expect(sentMoves(harness).isEmpty)
    }
}

private extension Result where Failure == Refusal {
    var refusal: Refusal? {
        if case .failure(let reason) = self { return reason }
        return nil
    }
}
