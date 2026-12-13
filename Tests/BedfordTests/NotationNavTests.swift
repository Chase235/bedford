import Board
import Foundation
import Game
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("The notation in a game in progress")
struct NotationNavTests {
    /// A real-time game against the Lichess AI with 1. e4 played and the reply held until the clock moves.
    private func game() async throws -> (Harness, AppModel) {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        var form = model.makeNewGameForm()
        form.kind = .ai
        form.timeMode = .realTime
        form.minutes = 10
        form.increment = 0
        form.aiLevel = 3
        #expect(await model.startNewGame(form) == .started)
        #expect(await eventually { model.rows.contains { $0.kind == .game } })
        let id = try #require(model.rows.first { $0.kind == .game }?.id)
        #expect(await model.openGame(id: id))
        #expect(await eventually { model.play != nil })
        let e4 = try #require(model.play?.board.position.legalMoves().first { $0.uci == "e2e4" })
        await model.place(e4)
        #expect(await eventually { model.play?.plyCount == 1 })
        return (harness, model)
    }

    private func reply(_ harness: Harness, _ model: AppModel) async {
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { model.play?.plyCount == 2 })
    }

    @Test("A click on a move shows the board after it, with its marks, and the last move is the game as it stands")
    func clickJumps() async throws {
        let (harness, model) = try await game()
        await reply(harness, model)
        model.showGame(atPly: 1)
        var play = try #require(model.play)
        #expect(play.ply == 1)
        #expect(play.board.viewingEarlier)
        #expect(play.board.lastMove?.uci == "e2e4")
        #expect(play.board.position == Position.start.applying(play.board.lastMove!))
        #expect(play.board.movableSide == nil)
        model.showGame(atPly: 0)
        #expect(model.play?.board.position == .start)
        #expect(model.play?.board.lastMove == nil)
        model.showGame(atPly: 2)
        play = try #require(model.play)
        #expect(!play.isViewingEarlier)
        #expect(play.board.movableSide == .white)
    }

    @Test("A move that arrives while looking back keeps the board, and the line and Back to now show it")
    func opponentMovesWhileLookingBack() async throws {
        let (harness, model) = try await game()
        await model.step(.back)
        #expect(model.play?.ply == 0)
        #expect(model.play?.hasMovedOn == false)
        await reply(harness, model)
        let play = try #require(model.play)
        #expect(play.ply == 0)
        #expect(play.board.position == .start)
        #expect(play.hasMovedOn)
        #expect(play.statusLine == "Start of the game. Your move. Down or Back to now returns.")
        await model.step(.end)
        #expect(model.play?.isViewingEarlier == false)
        #expect(model.play?.hasMovedOn == false)
        #expect(model.play?.board.lastMove != nil)
        #expect(model.play?.board.lastMove?.uci != "e2e4")
    }

    @Test("No move is made from an earlier position, and a press on a piece returns to the game first")
    func noMoveFromThePast() async throws {
        let (harness, model) = try await game()
        await reply(harness, model)
        model.showGame(atPly: 1)
        let d4 = try #require(Position.start.legalMoves().first { $0.uci == "d2d4" })
        await model.place(d4)
        #expect(model.play?.plyCount == 2)
        #expect(model.play?.ply == 1)
        #expect(model.legalDestinations(from: d4.from).isEmpty)
        #expect(model.pressedPieceLookingBack())
        #expect(model.play?.isViewingEarlier == false)
        #expect(model.play?.plyCount == 2)
        #expect(!model.pressedPieceLookingBack())
    }

    @Test("Back to now takes the primary style only once the game has moved on")
    func backToNowShowsTheMove() async throws {
        let (harness, model) = try await game()
        let stage = StageView(model: model)
        await model.step(.back)
        stage.sync()
        #expect(stage.statusLine.content.actions.first { $0.id == "back.now" }?.isPrimary == false)
        await reply(harness, model)
        stage.sync()
        #expect(stage.statusLine.content.actions.first { $0.id == "back.now" }?.isPrimary == true)
    }
}
