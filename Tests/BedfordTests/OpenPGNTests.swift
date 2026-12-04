import AppKit
import Foundation
import Lichess
import Testing

@testable import BedfordApp

private func gameStarted() -> LichessEvent {
    let text = """
    {"type":"gameStart","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
    """
    guard let event = try? JSONDecoder().decode(LichessEvent.self, from: Data(text.utf8)) else {
        fatalError("the recorded event no longer decodes")
    }
    return event
}

private let sampleURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/sample.pgn")

private func sampleText() throws -> String { try String(contentsOf: sampleURL, encoding: .utf8) }

private let nextStep = ["Choose", "Check", "Press", "opens when"]

private func hasNextStep(_ words: String) -> Bool { nextStep.contains { words.contains($0) } }

/// Answers with a file, or with nothing, and counts the asks, so no panel is ever shown.
private final class FakeChooser: FileChooser, @unchecked Sendable {
    private let lock = NSLock()
    private var asked = 0
    let url: URL?
    init(_ url: URL?) { self.url = url }
    var count: Int { lock.withLock { asked } }
    func chooseFile() async -> URL? {
        lock.withLock { asked += 1 }
        return url
    }
}

@MainActor
@Suite("Open a PGN file")
struct OpenPGNTests {
    @Test("A file opens in Review at its last move, with white at the bottom and its title from the tags")
    func opens() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openPGN(text: try sampleText(), name: "sample.pgn") == .opened)
        let replay = try #require(model.replay)
        #expect(model.surface == .review("file:sample.pgn"))
        #expect(replay.mode == .review)
        #expect(replay.plyCount == 45)
        #expect(replay.ply == 45)
        #expect(replay.board.orientation == .white)
        #expect(replay.title == "Anderssen, Adolf v Kieseritzky, Lionel")
        #expect(model.fileNotice == nil)
        #expect(model.command(.evaluate)?.isAvailable == true)
        await model.step(.back)
        #expect(model.replay?.ply == 44)
    }

    @Test("Ratings and the date show when the tags have them, and a question mark is no name")
    func tags() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let text = """
        [Event "?"]
        [Date "1999.03.04"]
        [White "Ada"]
        [Black "?"]
        [WhiteElo "1800"]
        [Result "*"]

        1. e4 e5 *
        """
        #expect(await model.openPGN(text: text, name: "tags.pgn") == .opened)
        let replay = try #require(model.replay)
        #expect(replay.detail.contains("1999"))
        #expect(replay.bottom.rating == 1800)
        #expect(replay.title == "Ada v Black")
    }

    @Test("With a game in progress the lock refuses in its own words and nothing of the file is readable")
    func lockRefuses() async throws {
        let harness = Harness.make(populated: true)
        let model = harness.model
        await model.start()
        let outcome = await model.openPGN(text: try sampleText(), name: "sample.pgn")
        guard case .refused(let words) = outcome else {
            Issue.record("the open was not refused")
            return
        }
        #expect(words == Words.refusal(.gameInProgress, closing: "Review") || words.contains("Review is closed"))
        #expect(hasNextStep(words))
        #expect(model.fileNotice == words)
        #expect(model.replay == nil)
        #expect(model.replaySession == nil)
        #expect(model.play == nil)
        #expect(model.surface == .overview)
    }

    @Test("A game that starts while the file is opening closes it before it shows a move")
    func gameStartsInTheGap() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.afterPermitIssued = { await model.handle(gameStarted()) }
        let outcome = await model.openPGN(text: try sampleText(), name: "sample.pgn")
        #expect(outcome == .refused(Words.refusal(.gameInProgress, closing: "Review")))
        #expect(model.replay == nil)
        #expect(model.replaySession == nil)
        #expect(model.surface == .overview)
    }

    @Test("A permit that ends closes the opened file like any review")
    func permitEnds() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openPGN(text: try sampleText(), name: "sample.pgn") == .opened)
        await model.handle(gameStarted())
        await settle()
        await model.refreshReplay()
        #expect(model.replay == nil)
        #expect(model.replaySession == nil)
        #expect(model.surface == .overview)
    }

    @Test("Garbage, an empty file and a file with no moves are each refused in words with a next step")
    func unreadable() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        for text in ["this is not chess", "", "   \n\n", "[White \"A\"]\n[Black \"B\"]\n\n*\n"] {
            let outcome = await model.openPGN(text: text, name: "x.pgn")
            #expect(outcome == .refused(AppModel.unreadableWords), "\(text.prefix(12))")
            #expect(model.replay == nil)
        }
        #expect(AppModel.unreadableWords.hasPrefix("This file holds no game Bedford can read."))
        #expect(hasNextStep(AppModel.unreadableWords))
    }

    @Test("An illegal move is refused with its move number and a next step")
    func illegalMove() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let moves = "1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6 8. c3 O-O 9. h3 Nb8 10. d4 Nbd7 11. Nbd2 Bb7 12. Bc2 Re8 13. Nf1 Bf8 14. Ke5 g6 *"
        let outcome = await model.openPGN(text: "[White \"A\"]\n[Black \"B\"]\n\n" + moves, name: "bad.pgn")
        guard case .refused(let words) = outcome else {
            Issue.record("the open was not refused")
            return
        }
        #expect(words.hasPrefix("Move 14 in this file is not legal, so the game cannot be opened."))
        #expect(hasNextStep(words))
        #expect(model.replay == nil)
    }

    @Test("A file over 5 MB is refused in words, as text and as a file, and is never opened")
    func oversize() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let text = try sampleText() + String(repeating: " ", count: AppModel.largestFile)
        let outcome = await model.openPGN(text: text, name: "big.pgn")
        #expect(outcome == .refused(AppModel.tooLargeWords))
        #expect(hasNextStep(AppModel.tooLargeWords))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bedford-\(UUID().uuidString).pgn")
        try Data(text.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await model.openPGN(file: url) == .refused(AppModel.tooLargeWords))
        #expect(model.replay == nil)
    }

    @Test("A file that is not there is refused in words")
    func missing() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nothing-\(UUID().uuidString).pgn")
        #expect(await model.openPGN(file: url) == .refused(AppModel.missingWords))
        #expect(hasNextStep(AppModel.missingWords))
    }

    @Test("A FEN start opens from that position")
    func fenStart() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let fen = "4k3/8/8/8/8/8/4P3/4K3 w - - 0 1"
        let text = "[White \"A\"]\n[Black \"B\"]\n[SetUp \"1\"]\n[FEN \"\(fen)\"]\n\n1. e4 Kd7 2. e5 *\n"
        #expect(await model.openPGN(text: text, name: "fen.pgn") == .opened)
        let replay = try #require(model.replay)
        #expect(replay.plyCount == 3)
        await model.step(.start)
        let start = try #require(model.replay?.board.position)
        #expect(start.fen.hasPrefix("4k3/8/8/8/8/8/4P3/4K3"))
    }

    @Test("Several games open the first, and the status line says so once")
    func severalGames() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        var text = ""
        for index in 1...6 {
            text += "[Event \"Game \(index)\"]\n[White \"Ada\(index)\"]\n[Black \"Bo\"]\n\n1. e4 e5 2. Nf3 *\n\n"
        }
        #expect(await model.openPGN(text: text, name: "many.pgn") == .opened)
        #expect(model.replay?.title == "Ada1 v Bo")
        #expect(model.replay?.statusLine == "This file holds 6 games. Bedford opened the first.")
        await model.step(.back)
        #expect(model.replay?.statusLine.contains("Bedford opened the first") == false)
    }

    @Test("A bad later game does not close the first")
    func badLaterGame() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let good = "[Event \"One\"]\n[White \"Ada\"]\n[Black \"Bo\"]\n\n1. e4 e5 *\n\n"
        let bad = "[Event \"Two\"]\n[White \"Cy\"]\n[Black \"Di\"]\n\n1. e4 Ke4 *\n"
        #expect(await model.openPGN(text: good + bad, name: "mixed.pgn") == .opened)
        #expect(model.replay?.title == "Ada v Bo")
        #expect(model.replay?.statusLine == "This file holds 2 games. Bedford opened the first.")
    }

    @Test("A game that is not standard chess is refused in words")
    func variant() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let text = "[Variant \"Crazyhouse\"]\n[White \"A\"]\n[Black \"B\"]\n\n1. e4 e5 *\n"
        #expect(await model.openPGN(text: text, name: "v.pgn") == .refused(AppModel.variantWords))
    }

    @Test("Open a PGN file is in the table with Cmd-O, collides with no other key, and is always enabled")
    func command() async throws {
        let harness = Harness.make(populated: true)
        let model = harness.model
        await model.start()
        let found = try #require(model.command(.openFile))
        #expect(found.title == "Open a PGN file")
        #expect(found.shortcut == Shortcut("o", .command))
        #expect(found.shortcut?.display == "Cmd-O")
        #expect(found.isAvailable)
        let others = model.commands.filter { $0.id != .openFile }.compactMap(\.shortcut)
        #expect(!others.contains(Shortcut("o", .command)))
        #expect(model.paletteEntries().contains { $0.id == .openFile })
    }

    @Test("The command asks the chooser, and opens what it answers through the lock")
    func commandOpens() async throws {
        let chooser = FakeChooser(sampleURL)
        let harness = Harness.make(populated: false, files: chooser)
        let model = harness.model
        await model.start()
        await model.run(.openFile)
        #expect(chooser.count == 1)
        #expect(model.replay?.plyCount == 45)
    }

    @Test("A cancelled panel changes nothing, and a refusal is shown through the notice")
    func commandRefuses() async throws {
        let cancelled = FakeChooser(nil)
        let quiet = Harness.make(populated: false, files: cancelled)
        await quiet.model.start()
        await quiet.model.run(.openFile)
        #expect(cancelled.count == 1)
        #expect(quiet.model.replay == nil && quiet.model.fileNotice == nil)

        let chooser = FakeChooser(sampleURL)
        let busy = Harness.make(populated: true, files: chooser)
        await busy.model.start()
        await busy.model.run(.openFile)
        #expect(chooser.count == 1)
        #expect(busy.model.replay == nil)
        #expect(busy.model.fileNotice?.contains("Review is closed") == true)
        await busy.model.run(.toggleSound)
        #expect(busy.model.fileNotice == nil)
    }

    @Test("A dropped file takes the same path as the panel, and only .pgn files are taken")
    func drop() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let stage = StageView(model: model)
        let task = try #require(stage.openDropped([sampleURL]))
        #expect(await task.value == .opened)
        #expect(model.replay?.plyCount == 45)
        #expect(stage.openDropped([]) == nil)

        let board = NSPasteboard(name: NSPasteboard.Name("bedford-drop-\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects([sampleURL as NSURL, URL(fileURLWithPath: "/tmp/notes.txt") as NSURL])
        #expect(StageView.pgnFiles(on: board) == [sampleURL])
        board.releaseGlobally()
    }

    @Test("A dropped file meets the lock like the panel does")
    func dropRefused() async throws {
        let harness = Harness.make(populated: true)
        let model = harness.model
        await model.start()
        let stage = StageView(model: model)
        let outcome = try #require(await stage.openDropped([sampleURL])?.value)
        guard case .refused = outcome else {
            Issue.record("the drop was not refused")
            return
        }
        #expect(model.replay == nil && model.replaySession == nil)
    }

    @Test("A file's title is cut to the surnames, as a library title is")
    func titleIsSurnames() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        #expect(await harness.model.openPGN(file: sampleURL) == .opened)
        let replay = try #require(harness.model.replay)
        #expect(RecordView.surnames(replay) == "Anderssen v Kieseritzky")
    }
}
