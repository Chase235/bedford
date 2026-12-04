import Foundation
import Lichess
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("New game")
struct NewGameTests {
    private func posts(_ harness: Harness) -> Int {
        harness.transport.requests.filter { $0.hasPrefix("POST") }.count
    }

    @Test("A real-time seek too fast for the server is refused in words before the server is asked")
    func realTimeRule() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        var form = harness.model.makeNewGameForm()
        form.kind = .realTime
        form.minutes = 5
        form.increment = 0
        let outcome = await harness.model.startNewGame(form)
        #expect(outcome == .refused("Games this fast cannot be played here. Lichess counts the increment as 40 seconds a move, and the total must reach 8 minutes."))
        #expect(posts(harness) == 0)

        form.minutes = 5
        form.increment = 5
        #expect(await harness.model.startNewGame(form) == .started)
        #expect(await eventually { posts(harness) == 1 })
    }

    @Test("Every check in the form says what is wrong and what to do")
    func checks() {
        var form = NewGameForm()
        form.kind = .namedPlayer
        form.username = ""
        #expect(form.refusal(gamesInProgress: 0) == "Enter the name of the player to challenge.")
        form.username = "bad name!"
        #expect(form.refusal(gamesInProgress: 0) == "Lichess names use letters, numbers, hyphens and underscores only.")
        form.username = "alice_b"
        #expect(form.refusal(gamesInProgress: 0) == nil)
        form.timeMode = .realTime
        form.minutes = 1
        #expect(form.refusal(gamesInProgress: 0) == "Bullet games cannot be played here. Lichess counts the increment as 40 seconds a move, and the total must reach 3 minutes.")
        form.minutes = 3
        #expect(form.refusal(gamesInProgress: 0) == nil)

        form.kind = .ai
        form.aiLevel = 9
        #expect(form.refusal(gamesInProgress: 0) == "Pick a Lichess AI level from 1 to 8.")
        form.aiLevel = 8
        #expect(form.refusal(gamesInProgress: 0) == nil)

        form.kind = .correspondence
        form.days = 4
        #expect(form.refusal(gamesInProgress: 0) == "Days per move can be 1, 2, 3, 5, 7, 10 or 14.")
        form.days = 14
        #expect(form.refusal(gamesInProgress: 0) == nil)
        #expect(form.refusal(gamesInProgress: 200) == "You have 200 games in progress. Lichess allows no more, so finish one first.")

        form.kind = .onThisMac
        #expect(form.refusal(gamesInProgress: 200) == nil)
    }

    @Test("Signed out, a Lichess game is refused in words and a game on this Mac is not")
    func signedOut() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        var form = NewGameForm()
        form.kind = .correspondence
        #expect(await harness.model.startNewGame(form) == .refused("Sign in with Lichess to start a game there. A game on this Mac needs no account."))
        form.kind = .onThisMac
        #expect(await harness.model.startNewGame(form) == .started)
        #expect(harness.model.surface == .game("local-1"))
        #expect(posts(harness) == 0)
    }

    @Test("The sixth seek is warned about first, and goes through once the player agrees")
    func sixthSeek() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        var form = harness.model.makeNewGameForm()
        form.kind = .correspondence
        for _ in 0..<5 { #expect(await harness.model.startNewGame(form) == .started) }
        let outcome = await harness.model.startNewGame(form)
        #expect(outcome == .needsConfirmation("You have opened five seeks. Another will cancel the oldest, and Bedford cannot list or cancel them."))
        #expect(posts(harness) == 5)
        #expect(await harness.model.startNewGame(form, confirmingSeekLimit: true) == .started)
        #expect(posts(harness) == 6)
    }

    @Test("The last settings are remembered, and Rated always starts as casual")
    func remembered() async throws {
        let settings = MemorySettings()
        let harness = Harness.make(populated: false, settings: settings)
        await harness.model.start()
        var form = harness.model.makeNewGameForm()
        #expect(form.rated == false)
        form.kind = .correspondence
        form.days = 7
        form.color = .black
        form.rated = true
        #expect(await harness.model.startNewGame(form) == .started)

        let next = harness.model.makeNewGameForm()
        #expect(next.days == 7)
        #expect(next.color == .black)
        #expect(next.kind == .correspondence)
        #expect(next.rated == false)
        #expect(settings.loadForm()?.rated == false)
    }

    @Test("A named player and Lichess AI are asked for through the client")
    func namedAndAI() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        var form = harness.model.makeNewGameForm()
        form.kind = .namedPlayer
        form.username = "alice"
        form.timeMode = .correspondence
        #expect(await harness.model.startNewGame(form) == .started)
        #expect(harness.transport.requests.contains("POST /api/challenge/alice"))
        #expect(harness.model.rows.contains { $0.group == .seeking && $0.opponent == "alice" })

        form.kind = .ai
        form.aiLevel = 4
        form.timeMode = .realTime
        form.minutes = 10
        #expect(await harness.model.startNewGame(form) == .started)
        #expect(harness.transport.requests.contains("POST /api/challenge/ai"))
    }

    @Test("A game on this Mac starts a local game and needs no request")
    func onThisMac() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        var form = harness.model.makeNewGameForm()
        form.kind = .onThisMac
        form.color = .black
        #expect(await harness.model.startNewGame(form) == .started)
        #expect(harness.transport.requests.filter { $0.contains("/board/") || $0.hasPrefix("POST") }.isEmpty)
        #expect(await eventually { harness.model.play != nil })
        let play = try #require(harness.model.play)
        #expect(play.isLocal)
        #expect(play.board.orientation == .black)
        #expect(play.board.movableSide == .white)
        #expect(play.statusLine == "White to move")
        let move = try #require(play.board.position.legalMoves().first { $0.uci == "e2e4" })
        await harness.model.place(move)
        #expect(await eventually { harness.model.play?.board.movableSide == .black })
        #expect(harness.model.play?.moves.first?.white == "e4")
    }
}

@MainActor
@Suite("Typed entry on the board")
struct TypedEntryTests {
    @Test("Characters go in, the legal moves that match come out, and Return plays the unique one")
    func typing() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        await harness.model.openLocalGame()
        #expect(await eventually { harness.model.play != nil })
        let model = harness.model
        model.type("N")
        #expect(model.play?.typed.matches.count == 4)
        #expect(model.play?.statusLine.hasPrefix("N. 4 moves match: ") == true)
        model.type("f")
        #expect(model.play?.typed.unique?.uci == "g1f3")
        #expect(model.play?.statusLine == "Nf3. Return plays it.")
        model.deleteTyped()
        #expect(model.play?.typed.matches.count == 4)
        model.type("f3")
        #expect(model.command(.sendMove)?.isAvailable == true)
        await model.run(.sendMove)
        #expect(await eventually { model.play?.moves.first?.white == "Nf3" })
        #expect(model.play?.typed.isEmpty == true)
        #expect(model.play?.statusLine == "Black to move")
    }
}
