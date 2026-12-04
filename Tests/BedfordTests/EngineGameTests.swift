import FairPlay
import Foundation
import Game
import Lichess
import Review
import Rules
import Testing

@testable import BedfordApp

private func gameStarted() -> LichessEvent {
    let line = """
    {"type":"gameStart","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
    """
    guard let event = try? JSONDecoder().decode(LichessEvent.self, from: Data(line.utf8)) else {
        fatalError("the recorded event no longer decodes")
    }
    return event
}

private final class OpponentLog: @unchecked Sendable {
    private let lock = NSLock()
    private var ended: ContinuousClock.Instant?
    private var count = 0

    var endedAt: ContinuousClock.Instant? { lock.withLock { ended } }
    var made: Int { lock.withLock { count } }
    func noteMade() { lock.withLock { count += 1 } }
    func noteEnded() { lock.withLock { if ended == nil { ended = .now } } }
}

private struct LoggedOpponent: PracticeOpponent {
    let inner: InstantOpponent
    let log: OpponentLog
    var permit: PracticePermit { inner.permit }
    var name: String { inner.name }
    func reply(start: Position, moves: [Move]) async -> Move? { await inner.reply(start: start, moves: moves) }
    func end() async { log.noteEnded() }
}

private struct LoggedMaker: PracticeOpponentMaker {
    let log = OpponentLog()
    var missing: String? { nil }

    func make(_ permit: PracticePermit, level: EngineLevel) -> any PracticeOpponent {
        log.noteMade()
        return LoggedOpponent(inner: InstantOpponent(permit: permit, name: level.name, recorded: ["e5"]), log: log)
    }
}

private let closedWords = "The engine is closed while a game of yours is in progress."
private let installedEngine = "/opt/homebrew/bin/stockfish"

@MainActor
@Suite("Engine game")
struct EngineGameTests {
    private func engineForm(_ model: AppModel, level: Int = 3) -> NewGameForm {
        var form = model.makeNewGameForm()
        form.kind = .engine
        form.aiLevel = level
        form.color = .white
        return form
    }

    private func posts(_ harness: Harness) -> Int {
        harness.transport.requests.filter { $0.hasPrefix("POST") }.count
    }

    @Test("With a game in progress the kind is unavailable, the form says why, and nothing starts")
    func closedWhileAGameStands() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let words = await harness.model.engineGameRefusal()
        #expect(words == closedWords)
        var state = NewGameFormState(
            form: engineForm(harness.model), isSignedIn: true, gamesInProgress: 8, engineRefusal: words
        )
        #expect(!state.isOn(.engine))
        #expect(state.refusal == closedWords)
        #expect(!state.canStart)
        #expect(state.refusalField == .kind)
        state.engineRefusal = nil
        #expect(state.isOn(.engine) && state.canStart)

        #expect(await harness.model.startNewGame(engineForm(harness.model)) == .refused(closedWords))
        #expect(harness.model.surface == .overview)
        #expect(harness.model.play == nil)
    }

    @Test("The form lists the sixth kind, dimmed, with the reason in words while a game stands")
    func formCard() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let card = NewGameCard(model: harness.model)
        card.opened()
        defer { card.close() }
        #expect(card.kindRowSpoken.count == 6)
        #expect(card.kindRowSpoken.last == "Engine on this Mac")
        #expect(await eventually { card.state.engineRefusal != nil })
        #expect(card.kindRow.segments.last?.isOn == false)
        #expect(card.engineClosedLine == closedWords)
    }

    @Test("A list that could not be read, and a list of fifty, keep the engine closed")
    func unknownMeansClosed() async throws {
        let harness = Harness.make(populated: false, fillers: 50)
        await harness.model.start()
        let words = try #require(await harness.model.engineGameRefusal())
        #expect(words.hasPrefix("Bedford cannot tell that no game of yours is in progress"))
        #expect(await harness.model.openEngineGame(level: 3, side: .white) == words)
    }

    @Test("Signed in with no game in progress, or signed out, the engine game starts and the machine is named", arguments: [true, false])
    func starts(signedIn: Bool) async throws {
        let harness = Harness.make(populated: false, signedIn: signedIn)
        await harness.model.start()
        #expect(await harness.model.engineGameRefusal() == nil)
        #expect(await harness.model.startNewGame(engineForm(harness.model)) == .started)
        #expect(await eventually { harness.model.play != nil })
        let play = try #require(harness.model.play)
        #expect(play.isLocal)
        #expect(play.top.name == "Stockfish, level 3")
        #expect(play.bottom.name == "You")
        #expect(play.board.movableSide == .white)

        await harness.model.place(try #require(Move(uci: "e2e4")))
        #expect(await eventually { harness.model.play?.plyCount == 2 })
        #expect(harness.model.play?.statusLine == "Your move")
        #expect(harness.model.play?.moves.first?.black == "e5")
        #expect(harness.model.replay == nil, "nothing is evaluated or reviewed")
        #expect(posts(harness) == 0, "nothing is sent to Lichess")
        #expect(harness.model.rows.allSatisfy { $0.kind != .game }, "the engine game is no row in the list")
        await harness.model.closeGame()
    }

    @Test("A level outside 1 to 8 is refused in words")
    func badLevel() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(await harness.model.startNewGame(engineForm(harness.model, level: 9)) == .refused("Pick a level from 1 to 8."))
        #expect(await harness.model.openEngineGame(level: 0, side: .white) == "Pick a level from 1 to 8.")
    }

    @Test("A game that starts ends the engine within 100 ms, and the game goes on as two players with the reason in the status line")
    func gameStartEndsTheEngine() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        let maker = LoggedMaker()
        harness.model.practiceMakerOverride = maker
        #expect(await harness.model.openEngineGame(level: 3, side: .white) == nil)
        #expect(await eventually { harness.model.play != nil })
        await harness.model.place(try #require(Move(uci: "e2e4")))
        #expect(await eventually { harness.model.play?.plyCount == 2 })

        let before = ContinuousClock.now
        await harness.model.handle(gameStarted())
        #expect(await eventually { maker.log.endedAt != nil })
        let ended = try #require(maker.log.endedAt)
        if QuietRun.isOn { #expect(ended - before < .milliseconds(100)) }

        #expect(await eventually { harness.model.play?.kind == .local })
        let play = try #require(harness.model.play)
        #expect(play.statusLine == "A game of yours is in progress, so the engine was ended. Both sides are played on this Mac now.")
        #expect(play.top.name == "Black")
        #expect(play.plyCount == 2, "the game is kept")
        #expect(maker.log.made == 1, "no second engine is built")

        await harness.model.place(try #require(Move(uci: "g1f3")))
        #expect(await eventually { harness.model.play?.plyCount == 3 })
        #expect(harness.model.play?.board.movableSide == .black)
        await harness.model.place(try #require(Move(uci: "b8c6")))
        #expect(await eventually { harness.model.play?.plyCount == 4 })
        #expect(harness.model.play?.statusLine == "White to move")
        #expect(await harness.model.engineGameRefusal() == closedWords)
    }

    @Test("A list that turns old ends the engine, and a fresh read of an empty list brings one back")
    func oldListIsReadAgain() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        let maker = LoggedMaker()
        harness.model.practiceMakerOverride = maker
        #expect(await harness.model.openEngineGame(level: 3, side: .white) == nil)
        #expect(await eventually { harness.model.play != nil })
        let reads = harness.transport.requests.filter { $0.contains("/api/account/playing") }.count

        harness.clock.advance(by: .seconds(301))
        await harness.model.place(try #require(Move(uci: "e2e4")))
        #expect(await eventually { maker.log.made == 2 })
        #expect(maker.log.endedAt != nil, "the first engine was ended")
        #expect(harness.transport.requests.filter { $0.contains("/api/account/playing") }.count > reads)
        #expect(await eventually { harness.model.play?.plyCount == 2 })
        #expect(harness.model.play?.kind == .realTime)
        #expect(harness.model.play?.top.name == "Stockfish, level 3")
        await harness.model.closeGame()
    }

    @Test("A game whose event never arrived closes the engine, because the list is read fresh first")
    func missedEventStillCloses() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        harness.model.eventsTask?.cancel()
        await harness.transport.world.newSeekGame(realTime: false, side: .white)
        harness.clock.advance(by: .seconds(100))
        let reads = harness.reads()
        let words = await harness.model.openEngineGame(level: 3, side: .white)
        #expect(words == closedWords)
        #expect(harness.reads() > reads, "the list was read before the permit")
        #expect(harness.model.play == nil)
    }

    @Test("With no engine installed the kind is unavailable and the words say what to do")
    func noEngineInstalled() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        harness.model.practiceMakerOverride = InstalledEngineMaker(url: URL(fileURLWithPath: "/nonexistent/engine"))
        #expect(await harness.model.engineGameRefusal() == EngineOpponent.missingWords)
        #expect(await harness.model.startNewGame(engineForm(harness.model)) == .refused(EngineOpponent.missingWords))
        #expect(harness.model.play == nil)
    }

    @Test(
        "The real engine answers through the model and is ended when a game starts",
        .enabled(if: FileManager.default.isExecutableFile(atPath: installedEngine), "needs /opt/homebrew/bin/stockfish"))
    func realEngine() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        harness.model.practiceMakerOverride = InstalledEngineMaker(url: URL(fileURLWithPath: installedEngine))
        #expect(await harness.model.openEngineGame(level: 1, side: .white) == nil)
        #expect(await eventually { harness.model.play != nil })
        await harness.model.place(try #require(Move(uci: "e2e4")))
        #expect(await eventually { harness.model.play?.plyCount == 2 })
        #expect(harness.model.play?.top.name == "Stockfish, level 1")
        await harness.model.handle(gameStarted())
        #expect(await eventually { harness.model.play?.kind == .local })
        await harness.model.closeGame()
    }

    @Test("Closing the game or opening another ends the engine")
    func closingEndsTheEngine() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        let maker = LoggedMaker()
        harness.model.practiceMakerOverride = maker
        #expect(await harness.model.openEngineGame(level: 3, side: .white) == nil)
        await harness.model.openOverview()
        #expect(maker.log.endedAt != nil)
    }
}
