import Foundation
import Rules
import Testing

@testable import Review

private let fullMoves = [
    23, 24, 17, 38, 25, 25, 42, 36, 52, 82, 41, 41, 46, 23, 41, 40, 34, 37, 19, 44, 58, 75, 136, 58, 42, 83, 69,
    37, 28, 32, 53, 34, 53, 25, 39, 32, 56, 40, 22, 46, 46, 56, 47, 38,
    28, 32, 30, 56, 41, 27, 37, 31, 74, 41, 46, 41, 47, 43, 56, 17, 67,
    28, 38, 45, 50, 51, 79, 29, 37, 21, 39, 23, 27, 49, 32, 38, 46, 62,
    43, 45, 42, 57, 41, 40, 39, 45,
]

/// The 86 games take about a minute to read in a debug build, so the suite reads them once.
private let bundled = Result { try WatchLibrary.bundled() }

@Suite("The Watch library")
struct LibraryTests {
    @Test("The library holds the 86 games of the research table and the later batch, each with a distinct id")
    func eightySixGames() throws {
        let library = try bundled.get()
        #expect(library.games.count == 86)
        #expect(Set(library.games.map(\.id)).count == 86)
        let lengths = library.games.map { ($0.record.moves.count + 1) / 2 }
        #expect(lengths == fullMoves)
    }

    @Test("Every bundled game replays legally from start to finish and ends where its result says")
    func legalAndConsistent() throws {
        let library = try bundled.get()
        for game in library.games {
            let record = game.record
            #expect(record.start == .start, "\(game.id) starts from the standard position")
            var position = record.start
            for (index, recorded) in record.moves.enumerated() {
                let next = position.applying(recorded.move)
                #expect(next != nil, "\(game.id) ply \(index + 1) is legal")
                position = try #require(next)
                #expect(position == record.positions[index + 1])
            }
            let result = try #require(record.tags["Result"], "\(game.id) has a result")
            switch (result, position.isCheckmate, position.isStalemate) {
            case ("1-0", true, _): #expect(position.sideToMove == .black, "\(game.id) mates Black")
            case ("0-1", true, _): #expect(position.sideToMove == .white, "\(game.id) mates White")
            case (_, true, _): Issue.record("\(game.id) ends in mate against a result of \(result)")
            case ("1/2-1/2", false, _): break
            case (_, _, true): Issue.record("\(game.id) ends in stalemate against a result of \(result)")
            case ("1-0", false, false), ("0-1", false, false): break
            default: Issue.record("\(game.id) has the result \(result)")
            }
        }
    }

    @Test("Every game carries the seven standard tags and no annotation")
    func cleanScores() throws {
        for game in try bundled.get().games {
            for tag in ["Event", "Site", "Date", "Round", "White", "Black", "Result"] {
                #expect(game.record.tags[tag] != nil, "\(game.id) has \(tag)")
            }
            #expect(game.record.tags.count == 7, "\(game.id) has only the seven")
            #expect(game.record.moves.allSatisfy { $0.comment == nil && $0.evaluation == nil }, "\(game.id) has no annotation")
        }
    }

    @Test("The library says for each game whether it has clocks: the four broadcast games do and the rest do not")
    func clocks() throws {
        let games = try bundled.get().games
        #expect(games.filter(\.hasClocks).map(\.id) == [
            "24-ding-gukesh-game-14", "25-gukesh-ding-game-1", "26-caruana-nakamura-2026", "27-duda-rapport-2022",
        ])
        #expect(games.filter { !$0.hasClocks }.count == 82)
        let broadcast = try #require(games.first { $0.id.hasPrefix("27") })
        #expect(broadcast.record.moves.filter { $0.clock != nil }.count == 136)
        #expect(broadcast.record.moves.last?.clock == nil)
    }

    @Test("A bundled game with clocks plays on its own think times and one without plays on the beat")
    func thinkTimesOfTheLibrary() throws {
        let games = try bundled.get().games
        let clocked = try #require(games.first { $0.id.hasPrefix("24") })
        let times = PGNPlayer.thinkTimes(for: clocked.record, beat: .seconds(2))
        #expect(times.count == clocked.record.moves.count)
        #expect(times.allSatisfy { $0 >= .zero })
        #expect(Set(times).count > 10)
        let plain = try #require(games.first { $0.id.hasPrefix("01") })
        #expect(Set(PGNPlayer.thinkTimes(for: plain.record, beat: .seconds(2))) == [.seconds(2)])
    }

    @Test("The notice names every game's source and the licence of the broadcast games")
    func notice() throws {
        let folder = try #require(WatchLibrary.folder)
        let text = try String(contentsOf: folder.appendingPathComponent("NOTICE"), encoding: .utf8)
        for game in try bundled.get().games { #expect(text.contains(game.id), "\(game.id) is named") }
        #expect(text.contains("broadcast games with clocks come from Lichess under CC BY-SA 4.0"))
    }

    @Test("Loading reads the tags and replays nothing, and a game replays on first use only")
    func lazyMoves() throws {
        let library = try WatchLibrary.load(from: try #require(WatchLibrary.folder))
        #expect(library.games.count == 86)
        #expect(library.games.allSatisfy { !$0.isParsed })
        #expect(library.games.allSatisfy { $0.tags["White"] != nil && $0.tags.count == 7 })
        let game = library.games[2]
        #expect(game.record.moves.count == 33)
        #expect(game.isParsed)
        #expect(library.games.filter(\.isParsed).count == 1)
    }

    @Test("A game that does not replay loads, and says so when its moves are asked for")
    func illegalGameFailsOnUse() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "[Event \"x\"]\n\n1. e4 e5 2. Ke4 *\n".write(to: folder.appendingPathComponent("illegal.pgn"), atomically: true, encoding: .utf8)
        let game = try #require(try WatchLibrary.load(from: folder).games.first)
        #expect(game.tags["Event"] == "x")
        #expect(throws: PGNError.self) { try game.loadRecord() }
        #expect(game.record.moves.isEmpty)
    }

    @Test("Tags with escaped quotes are read from the text, and a clock comment marks the game")
    func tagReading() {
        let text = "[Event \"A \\\"quoted\\\" name\"]\n[White \"Smith, J\"]\n\n1. e4 { [%clk 0:03:00] } e5 *\n"
        #expect(PGNTags.read(text) == ["Event": "A \"quoted\" name", "White": "Smith, J"])
        #expect(WatchGame(id: "x", text: text, tags: PGNTags.read(text)).hasClocks)
    }

    @Test("A file that is unreadable or holds no tags makes the load fail and names the file")
    func badFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "1. e4 e5 *\n".write(to: folder.appendingPathComponent("a-bare.pgn"), atomically: true, encoding: .utf8)
        #expect(throws: LibraryError.unreadable(file: "a-bare.pgn")) { try WatchLibrary.load(from: folder) }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("a-bare.pgn"))
        try "[Event \"x\"]\n\n1. e4 e5 *\n".write(to: folder.appendingPathComponent("ok.pgn"), atomically: true, encoding: .utf8)
        let library = try WatchLibrary.load(from: folder)
        #expect(library.games.map(\.id) == ["ok"])
        #expect(library.games[0].hasClocks == false)
    }

    @Test("The off-main load reads the same games and fails the same way")
    func offMain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "[Event \"x\"]\n\n1. e4 e5 *\n".write(to: folder.appendingPathComponent("ok.pgn"), atomically: true, encoding: .utf8)
        #expect(try await WatchLibrary.loadOffMain(from: folder).games.map(\.id) == ["ok"])
        try "not a game".write(to: folder.appendingPathComponent("bad.pgn"), atomically: true, encoding: .utf8)
        await #expect(throws: LibraryError.unreadable(file: "bad.pgn")) { try await WatchLibrary.loadOffMain(from: folder) }
    }
}
