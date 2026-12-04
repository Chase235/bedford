import Board
import Design
import FairPlay
import Foundation
import Game
import Lichess
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("Opening and closing games")
struct OpenGameTests {
    private func made(delay: Duration = .zero) async -> (Harness, Journal) {
        let journal = Journal()
        let harness = Harness.make(populated: true, games: FakeFactory(journal: journal, delay: delay))
        await harness.model.start()
        return (harness, journal)
    }

    @Test("One game is open at a time, and the first is closed before the next is made")
    func oneAtATime() async throws {
        let (harness, journal) = await made()
        let model = harness.model
        #expect(await model.openGame(id: "dm0rapid"))
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(journal.entries == ["open dm0rapid", "close dm0rapid", "open dm1lowtm"])
        #expect(model.surface == .game("dm1lowtm"))
        #expect(model.openGameID == "dm1lowtm")
    }

    @Test("Opening the game that is already open keeps it")
    func sameGame() async throws {
        let (harness, journal) = await made()
        #expect(await harness.model.openGame(id: "dm0rapid"))
        #expect(await harness.model.openGame(id: "dm0rapid"))
        #expect(journal.entries == ["open dm0rapid"])
    }

    @Test("Two opens that overlap leave exactly one game open, and close the other")
    func overlapping() async throws {
        let (harness, journal) = await made(delay: .milliseconds(40))
        async let first = harness.model.openGame(id: "dm0rapid")
        async let second = harness.model.openGame(id: "dm1lowtm")
        let results = await [first, second]
        #expect(results.filter { $0 }.count == 1)
        let opened = journal.entries.filter { $0.hasPrefix("open") }.count
        let closed = journal.entries.filter { $0.hasPrefix("close") }.count
        #expect(opened - closed == 1)
        #expect(harness.model.openGameID != nil)
    }

    @Test("Closing a game closes its source and returns to the overview")
    func closing() async throws {
        let (harness, journal) = await made()
        #expect(await harness.model.openGame(id: "dm2danve"))
        #expect(await eventually { harness.model.play != nil })
        await harness.model.closeGame()
        #expect(journal.entries == ["open dm2danve", "close dm2danve"])
        #expect(harness.model.surface == .overview)
        #expect(harness.model.play == nil)
        await harness.model.closeGame()
        #expect(journal.entries.count == 2)
    }

    @Test("A game on this Mac replaces the open game, and closing it closes it too")
    func local() async throws {
        let (harness, journal) = await made()
        #expect(await harness.model.openGame(id: "dm0rapid"))
        #expect(await harness.model.openLocalGame(side: .white))
        #expect(journal.entries == ["open dm0rapid", "close dm0rapid", "open local"])
        #expect(harness.model.surface == .game("local-1"))
        await harness.model.openOverview()
        #expect(journal.entries.last == "close local")
    }

    @Test("A game that cannot be played is not opened, and the player is told")
    func unplayable() async throws {
        let (harness, journal) = await made()
        #expect(await harness.model.openGame(id: "dm7ishid") == false)
        #expect(journal.entries.isEmpty)
        #expect(harness.model.notice == "Bedford cannot play this game. Open it on lichess.org.")
    }

    @Test("Next and previous walk the games that need a move in the server's order, and wrap")
    func nextAndPrevious() async throws {
        let (harness, _) = await made()
        let model = harness.model
        func current() -> String? { if case .game(let id) = model.surface { return id } else { return nil } }
        #expect(await model.openNextGame())
        #expect(current() == "dm0rapid")
        #expect(await model.openNextGame())
        #expect(current() == "dm1lowtm")
        #expect(await model.openNextGame())
        #expect(current() == "dm2danve")
        #expect(await model.openNextGame())
        #expect(current() == "dm3okafo")
        #expect(await model.openNextGame())
        #expect(current() == "dm0rapid")
        #expect(await model.openNextGame(reversed: true))
        #expect(current() == "dm3okafo")
    }

    @Test("Next follows the server's order whatever the rows show")
    func urgencyNotRows() async throws {
        let (harness, _) = await made()
        let model = harness.model
        #expect(await model.openNextGame())
        _ = await harness.transport.world.move(id: "dm1lowtm", uci: "f1e2")
        await model.readList(.focus)
        #expect(model.rows.first { $0.id == "dm1lowtm" }?.group == .yourMove)
        #expect(await model.openNextGame())
        #expect(model.surface == .game("dm2danve"))
        #expect(model.command(.nextGame)?.isAvailable == true)
    }

    @Test("With no game needing a move there is no next game")
    func nothingNext() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(await harness.model.openNextGame() == false)
        #expect(harness.model.command(.nextGame)?.isAvailable == false)
    }

    @Test("Cmd-1 to Cmd-9 open the first nine rows that open, and a finished row opens in Review when allowed")
    func rowNumbers() async throws {
        let (harness, _) = await made()
        let model = harness.model
        #expect(model.shortcutRows.first?.id == "dm0rapid")
        #expect(await model.openRow(number: 2))
        #expect(model.surface == .game("dm1lowtm"))
        #expect(await model.openRow(number: 40) == false)
    }
}

@MainActor
@Suite("Playing a demo game")
struct DemoPlayTests {
    @Test("A real-time move is shown at once, and the scripted reply comes a second later")
    func scriptedReply() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(await model.openGame(id: "dm0rapid"))
        #expect(await eventually { model.play?.plyCount == 12 })
        var play = try #require(model.play)
        #expect(play.statusLine == "Your move")
        #expect(play.board.movableSide == .white)
        #expect(play.bottom.name == "demo" && play.top.name == "Brandt")
        #expect(play.top.taken == [.knight] && play.bottom.taken == [.bishop])
        #expect(play.top.lead == 0 && play.bottom.lead == 0)
        #expect(play.board.kind == .realTime)

        let queen = try #require(play.board.position.legalMoves().first { $0.uci == "d1d2" })
        await model.place(queen)
        #expect(await eventually { model.play?.plyCount == 13 })
        play = try #require(model.play)
        #expect(play.statusLine == "Qd2 sent. Waiting for their move.")
        #expect(model.rows.first { $0.id == "dm0rapid" }?.group == .waiting)

        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { model.play?.plyCount == 14 })
        play = try #require(model.play)
        #expect(play.board.lastMove?.uci == "e8g8")
        #expect(play.statusLine == "Your move")
    }

    @Test("A correspondence move is placed, then sent, and stepping back says where the player is")
    func placedThenSent() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play?.plyCount == 14 })
        var play = try #require(model.play)
        #expect(play.board.kind == .correspondence)
        #expect(play.bottom.clock?.text(at: harness.now) == "5h 40m")
        #expect(play.bottom.clock?.isLow(at: harness.now) == true)
        #expect(play.actions.map(\.kind).contains(.send) == false)

        let move = try #require(play.board.position.legalMoves().first { $0.uci == "f1e2" })
        await model.place(move)
        #expect(await eventually { model.play?.board.placedMove != nil })
        play = try #require(model.play)
        #expect(play.statusLine == "Be2 placed. Return sends, Escape takes it back.")
        #expect(play.actions.first { $0.kind == .send }?.isEnabled == true)
        #expect(model.command(.sendMove)?.isAvailable == true)
        #expect(model.command(.takeBackMove)?.isAvailable == true)

        await model.perform(.takeBackMove)
        #expect(await eventually { model.play?.board.placedMove == nil })
        await model.place(move)
        #expect(await eventually { model.play?.board.placedMove != nil })
        #expect(model.play?.plyCount == 14)
        await model.perform(.send)
        #expect(await eventually { model.play?.plyCount == 15 })
        #expect(model.play?.statusLine == "Be2 sent. Waiting for their move.")

        await model.step(.back)
        play = try #require(model.play)
        #expect(play.statusLine == "Move 14 of 15, looking back. Down or Back to now returns.")
        #expect(play.board.viewingEarlier)
        #expect(play.board.movableSide == nil)
        #expect(play.actions.isEmpty)
        await model.step(.start)
        #expect(model.play?.statusLine == "Start of the game. Down or Back to now returns.")
        #expect(model.play?.board.position == .start)
        await model.step(.end)
        #expect(model.play?.isViewingEarlier == false)
        #expect(model.play?.board.movableSide == .white)
    }

    @Test("Resigning ends the game, the status line says who won, and review opens once nothing is in progress")
    func resigning() async throws {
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
        let resign = try #require(model.play?.actions.first { $0.kind == .abort })
        #expect(resign.hold == Motion.hold)
        let play = try #require(model.play)
        let move = try #require(play.board.position.legalMoves().first { $0.uci == "e2e4" })
        await model.place(move)
        #expect(await eventually { model.play?.plyCount == 1 })
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { model.play?.plyCount == 2 })
        #expect(model.play?.actions.first { $0.kind == .resign }?.hold == Motion.hold)
        await model.perform(.resign)
        #expect(await eventually { model.play?.result != nil })
        #expect(model.play?.statusLine == "White resigned. Black wins.")
        #expect(model.play?.board.resultPlates.count == 2)
        #expect(await eventually { model.rows.first { $0.id == id }?.mark == .dash })
        #expect(await eventually { model.lastLockUpdate.map { if case .known(let games, _) = $0.knowledge { games.isEmpty } else { false } } == true })
        #expect(await model.openReview(of: id) == .opened)
        #expect(model.surface == .review(id))
        #expect(model.play == nil)
    }
}

@MainActor
@Suite("The status line")
struct StatusLineTests {
    private func line(_ snapshot: GameSnapshot, typed: TypedMoveState = .empty, viewing: Int? = nil, notice: String? = nil) -> String {
        Presenter.statusLine(snapshot: snapshot, typed: typed, viewing: viewing, reviewNotice: notice)
    }

    @Test("Whose move it is")
    func turn() {
        #expect(line(snapshot("e4", side: .black)) == "Your move")
        #expect(line(snapshot("e4", side: .white)) == "Their move")
        #expect(line(snapshot("", side: .white, kind: .local)) == "White to move")
        #expect(line(snapshot("e4 f5 Qh5+", side: .white)) == "Check")
    }

    @Test("Every send state in the spec's words")
    func sendStates() throws {
        let knight = try #require(Move(uci: "g1f3"))
        #expect(line(snapshot("e4 e5", sendState: .placed, placed: knight)) == "Nf3 placed. Return sends, Escape takes it back.")
        #expect(line(snapshot("e4 e5", kind: .realTime, sendState: .sending, placed: knight)) == "Sending Nf3.")
        #expect(line(snapshot("e4 e5 Nf3", sendState: .sent)) == "Nf3 sent. Waiting for their move.")
        #expect(line(snapshot("e4 e5", sendState: .refused(reason: "That move is not legal."))) == "That move is not legal. Take the move back and place another.")
        let premove = try #require(Move(uci: "b8c6"))
        #expect(line(snapshot("e4 e5 Nf3", side: .black, kind: .realTime, premove: premove)) == "Premove Nc6. Escape clears.")
    }

    @Test("Offers, from the other side and from the player")
    func offers() {
        let theirs = PendingOffers(drawOfferedBy: .black)
        #expect(line(snapshot("e4 e5", offers: theirs)) == "Draw offered.")
        #expect(line(snapshot("e4 e5", offers: PendingOffers(drawOfferedBy: .white))) == "You offered a draw. Waiting for an answer.")
        #expect(line(snapshot("e4 e5", offers: PendingOffers(takebackProposedBy: .black))) == "Takeback offered.")
        #expect(line(snapshot("e4 e5", offers: PendingOffers(takebackProposedBy: .white))) == "You asked for a takeback. Waiting for an answer.")
    }

    @Test("Every ending in the spec's words, and a notice")
    func endings() {
        let table: [(GameResult, String)] = [
            (GameResult(outcome: .win(.white), reason: .checkmate), "Checkmate. White wins."),
            (GameResult(outcome: .win(.black), reason: .checkmate), "Checkmate. Black wins."),
            (GameResult(outcome: .win(.white), reason: .resignation), "Black resigned. White wins."),
            (GameResult(outcome: .win(.black), reason: .resignation), "White resigned. Black wins."),
            (GameResult(outcome: .win(.white), reason: .time), "White wins on time."),
            (GameResult(outcome: .win(.black), reason: .time), "Black wins on time."),
            (GameResult(outcome: .draw, reason: .agreement), "Draw by agreement."),
            (GameResult(outcome: .draw, reason: .stalemate), "Stalemate. Draw."),
            (GameResult(outcome: .draw, reason: .repetition), "Draw by repetition."),
            (GameResult(outcome: .draw, reason: .fiftyMoveRule), "Draw by the fifty-move rule."),
            (GameResult(outcome: .draw, reason: .insufficientMaterial), "Draw by insufficient material."),
            (GameResult(outcome: .aborted, reason: .aborted), "Game aborted."),
        ]
        for (result, words) in table { #expect(line(snapshot("e4 e5", result: result)) == words) }
        let done = GameResult(outcome: .win(.white), reason: .checkmate)
        #expect(line(snapshot("e4 e5", result: done), notice: "Review is closed while any of your games is in progress.") == "Review is closed while any of your games is in progress.")
        #expect(line(snapshot("e4 e5", notice: "The connection to this game was lost.")) == "The connection to this game was lost.")
    }

    @Test("Looking back, and the moves typed so far")
    func lookingBack() {
        #expect(line(snapshot("e4 e5 Nf3 Nc6"), viewing: 2) == "Move 2 of 4, looking back. Down or Back to now returns.")
        #expect(line(snapshot("e4 e5 Nf3 Nc6"), viewing: 0) == "Start of the game. Down or Back to now returns.")
        let typed = TypedMove.match("Nf", in: position(""))
        #expect(line(snapshot("", side: .white), typed: typed) == "Nf3. Return plays it.")
    }

    @Test("The actions available now, and the hold each needs")
    func actions() {
        let live = Presenter.actions(for: snapshot("e4 e5 Nf3 Nc6"))
        #expect(live.map(\.kind) == [.offerDraw, .askTakeback, .resign])
        #expect(live.first { $0.kind == .resign }?.hold == 1.0)
        #expect(live.first { $0.kind == .offerDraw }?.hold == nil)
        #expect(Presenter.actions(for: snapshot("e4", abortable: true)).map(\.kind).contains(.abort))
        let offered = Presenter.actions(for: snapshot("e4 e5", offers: PendingOffers(drawOfferedBy: .black)))
        #expect(offered.map(\.kind).starts(with: [.acceptDraw, .declineDraw]))
        #expect(offered.first { $0.kind == .acceptDraw }?.hold == 1.0)
        #expect(offered.first { $0.kind == .declineDraw }?.hold == nil)
        let takeback = Presenter.actions(for: snapshot("e4 e5", offers: PendingOffers(takebackProposedBy: .black)))
        #expect(takeback.map(\.kind).contains(.acceptTakeback))
        let move = Move(uci: "g1f3")
        let placed = Presenter.actions(for: snapshot("e4 e5", sendState: .placed, placed: move))
        #expect(placed.map(\.kind).starts(with: [.send, .takeBackMove]))
        let sending = Presenter.actions(for: snapshot("e4 e5", kind: .realTime, sendState: .sending, placed: move))
        #expect(sending.allSatisfy { !$0.isEnabled })
        #expect(Presenter.actions(for: snapshot("e4 e5", result: GameResult(outcome: .draw, reason: .agreement))).isEmpty)
    }

    @Test("A clock reads as the spec says, and low time holds")
    func clocks() {
        #expect(TimeText.realTime(.seconds(754)) == "12:34")
        #expect(TimeText.realTime(.milliseconds(9_400)) == "9.4")
        #expect(TimeText.realTime(.seconds(3_723)) == "1:02:03")
        #expect(TimeText.correspondence(.seconds(2 * 86_400 + 4 * 3600)) == "2d 4h")
        #expect(TimeText.correspondence(.seconds(18 * 3600 + 20 * 60)) == "18h 20m")
        #expect(TimeText.correspondence(.seconds(42 * 60)) == "42m")
        let reading = ClockReading(remaining: .seconds(100), learnedAt: .now)
        let display = ClockDisplay(reading: reading, runs: true, scale: .realTime(initial: .seconds(900)))
        #expect(display.remaining(at: reading.learnedAt.advanced(by: .seconds(30))) == .seconds(70))
        #expect(display.isLow(at: reading.learnedAt) == false)
        #expect(display.isLow(at: reading.learnedAt.advanced(by: .seconds(50))))
        let still = ClockDisplay(reading: reading, runs: false, scale: .correspondence(period: .seconds(3 * 86_400)))
        #expect(still.remaining(at: reading.learnedAt.advanced(by: .seconds(30))) == .seconds(100))
        #expect(still.isLow(at: reading.learnedAt))
    }
}
