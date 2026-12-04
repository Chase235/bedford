import FairPlay
import Foundation
import Rules
import Testing

@testable import Review

/// Two analysed games that ship inside the pinned API spec (doc/specs/examples/games-exportOneGame.json.yaml and
/// games-apiGamesUserJson.json.yaml), with Lichess's own results. `m` marks a mate, and a 1 in `differs` marks a ply
/// where the stored analysis holds a better line, so the move played was not the engine's choice.
private struct Recorded {
    var scores: String
    var differs: String
    var judgments: [Int: Judgment]
    var white: Int
    var black: Int

    var parsed: [Score] {
        // lila modules/tree/src/main/eval.scala line 30: an analysis with no first score starts at +15.
        [.centipawns(15)] + scores.split(separator: ",").map { token in
            token.hasPrefix("m") ? .mate(Int(token.dropFirst())!) : .centipawns(Int(token)!)
        }
    }

    var analysis: GameAnalysis {
        let played = Move(uci: "e2e4")!, other = Move(uci: "d2d4")!
        let choices: [Move?] = differs.map { $0 == "1" ? other : played }
        return GameAnalysis(
            scores: parsed, engineChoices: choices, played: Array(repeating: played, count: differs.count), firstMover: .white)
    }
}

private let q7ZvsdUF = Recorded(
    scores: "8,7,10,14,2,9,5,85,96,98,88,87,81,88,82,90,79,160,146,151,149,160,151,150,164,190,44,61,59,54,-34,158,142,183,177,340,169,200,120,167,147,200,92,102,95,95,61,79,72,201,190,183,106,108,93,101,101,107,100,105,103,118,117,116,83,95,90,94,94,93,88,102,79,120,114,124,108,133,100,156,198,179,167,227,225,209,207,192,173,243,219,234,201,342,318,342,307,323,270,313,279,303,286,277,215,213,8,8,8,8,21,54,42,57,25,63,8,8,8,8,8,8,8,8,8",
    differs: "00000001000000000100000000100011000110100110000001001000000000000000000000000001000100000100010000000000001000000000100000000",
    judgments: [
        8: .inaccuracy, 18: .inaccuracy, 27: .mistake, 31: .inaccuracy, 32: .blunder, 36: .mistake, 37: .mistake,
        39: .inaccuracy, 43: .inaccuracy, 50: .mistake, 53: .inaccuracy, 90: .inaccuracy, 94: .mistake, 107: .blunder,
        117: .inaccuracy,
    ],
    white: 90, black: 90)

private let BLce71aZ = Recorded(
    scores: "18,32,20,31,0,0,0,4,-41,-18,-23,-30,-20,-25,-49,-40,-62,-1,0,-10,-35,-22,-37,-26,-119,-110,-234,-225,-229,-151,-153,-163,-267,-254,-491,-305,-305,-289,-351,-352,-331,-319,-597,-576,-562,-331,-388,-408,-377,-488,-452,-470,-1292,-1156,m-8,m-7,m-7,-1468,-1448,-902,m-7,m-6,m-6,m-6",
    differs: "0000000000000000010000001010010010110000001001000000101001001000",
    judgments: [
        18: .inaccuracy, 25: .inaccuracy, 27: .mistake, 30: .inaccuracy, 33: .inaccuracy, 35: .mistake, 36: .mistake,
        43: .mistake, 46: .mistake, 53: .mistake, 55: .inaccuracy, 58: .inaccuracy, 61: .mistake,
    ],
    white: 86, black: 92)

@Suite("Review numbers")
struct ReviewNumbersTests {
    @Test("Winning chances follow Lichess's curve, with the ceiling at ten pawns and a mate at the ceiling")
    func winningChances() {
        let expected: [(Int, Double)] = [(0, 50.0), (50, 54.6), (100, 59.1), (200, 67.6), (300, 75.1), (500, 86.3), (1000, 97.5)]
        for (centipawns, percent) in expected {
            #expect(abs(ReviewNumbers.winPercent(.centipawns(centipawns)) - percent) < 0.05, "\(centipawns)")
            #expect(abs(ReviewNumbers.winPercent(.centipawns(-centipawns)) - (100 - percent)) < 0.05, "\(-centipawns)")
        }
        #expect(ReviewNumbers.winPercent(.centipawns(4000)) == ReviewNumbers.winPercent(.centipawns(1000)))
        #expect(ReviewNumbers.winPercent(.mate(3)) == ReviewNumbers.winPercent(.centipawns(1000)))
        #expect(ReviewNumbers.winPercent(.mate(-1)) == ReviewNumbers.winPercent(.centipawns(-1000)))
        #expect(ReviewNumbers.winningChances(centipawns: 0) == 0)
        #expect(abs(ReviewNumbers.graphChances(.mate(2)) - 0.951) < 0.001)
        #expect(ReviewNumbers.winningChances(centipawns: Int.max) == 1)
        #expect(ReviewNumbers.winningChances(centipawns: Int.min) == -1)
    }

    @Test("A move's accuracy falls on Lichess's curve, and a move that loses nothing scores 100")
    func moveAccuracy() {
        #expect(ReviewNumbers.moveAccuracy(before: 50, after: 50) == 100)
        #expect(ReviewNumbers.moveAccuracy(before: 50, after: 60) == 100)
        let expected: [(Double, Double)] = [(1, 96.6), (5, 80.8), (10, 64.6), (20, 41.0), (40, 15.9)]
        for (lost, accuracy) in expected {
            #expect(abs(ReviewNumbers.moveAccuracy(before: 60, after: 60 - lost) - accuracy) < 0.06, "\(lost)")
        }
        #expect(ReviewNumbers.moveAccuracy(before: 100, after: 0) == 0)
    }

    @Test("The thresholds are 0.1, 0.2 and 0.3 of winning chances, from the mover's side")
    func thresholds() {
        func judge(_ before: Int, _ after: Int, _ mover: Side = .white) -> Judgment? {
            ReviewNumbers.judgment(before: .centipawns(before), after: .centipawns(after), mover: mover, playedEngineChoice: false)
        }
        #expect(judge(0, -54) == nil)
        #expect(judge(0, -56) == .inaccuracy)
        #expect(judge(0, -109) == .inaccuracy)
        #expect(judge(0, -111) == .mistake)
        #expect(judge(0, -167) == .mistake)
        #expect(judge(0, -169) == .blunder)
        #expect(judge(0, 169, .black) == .blunder)
        #expect(judge(0, 169) == nil, "a gain is never marked")
        #expect(judge(300, 150) == .mistake)
        #expect(judge(300, 100) == .blunder)
        #expect(Judgment.inaccuracy.mark == "?!")
        #expect(Judgment.mistake.mark == "?")
        #expect(Judgment.blunder.mark == "??")
    }

    @Test("A move that was the engine's own first choice is never marked")
    func gate() {
        #expect(ReviewNumbers.judgment(before: .centipawns(0), after: .centipawns(-400), mover: .white, playedEngineChoice: true) == nil)
        #expect(ReviewNumbers.judgment(before: .centipawns(0), after: .centipawns(-400), mover: .white, playedEngineChoice: false) == .blunder)
    }

    @Test("A mate created or lost is graded by how lost or won the game already was")
    func mates() {
        func judge(_ before: Score, _ after: Score, _ mover: Side) -> Judgment? {
            ReviewNumbers.judgment(before: before, after: after, mover: mover, playedEngineChoice: false)
        }
        #expect(judge(.centipawns(-1292), .mate(-8), .white) == .inaccuracy)
        #expect(judge(.centipawns(-902), .mate(-7), .white) == .mistake)
        #expect(judge(.centipawns(-247), .mate(-2), .white) == .blunder)
        #expect(judge(.centipawns(247), .mate(2), .black) == .blunder)
        #expect(judge(.mate(-7), .centipawns(-1468), .black) == .inaccuracy)
        #expect(judge(.mate(-7), .centipawns(-800), .black) == .mistake)
        #expect(judge(.mate(-7), .centipawns(-100), .black) == .blunder)
        #expect(judge(.mate(3), .mate(-2), .white) == .blunder)
        #expect(judge(.mate(3), .mate(5), .white) == nil, "a slower mate is not judged")
        #expect(judge(.centipawns(500), .mate(4), .white) == nil)
    }

    @Test("The numbers reproduce Lichess's accuracy and every judgment on two recorded games")
    func recordedGames() {
        for (name, game) in [("q7ZvsdUF", q7ZvsdUF), ("BLce71aZ", BLce71aZ)] {
            let analysis = game.analysis
            #expect(analysis.whiteAccuracy == game.white, "\(name) white")
            #expect(analysis.blackAccuracy == game.black, "\(name) black")
            #expect(analysis.judgments == game.judgments, "\(name) judgments")
        }
    }

    /// lila modules/analyse/src/test/AccuracyPercentTest.scala lines 15 to 65, with its targets and tolerances.
    @Test("Game accuracy meets lila's own test table")
    func accuracyTargets() {
        func compute(_ centipawns: [Int]) -> (white: Double?, black: Double?) {
            ReviewNumbers.gameAccuracy(scores: ([15] + centipawns).map(Score.centipawns), firstMover: .white)
        }
        func close(_ value: Double?, _ target: Double, _ within: Double) -> Bool { value.map { abs($0 - target) <= within } ?? false }
        #expect(compute([]).white == nil)
        #expect(compute([15]).white == nil, "one move gives no accuracy to either side")
        #expect(compute([15]).black == nil)
        #expect(close(compute([15, 15]).white, 100, 1) && close(compute([15, 15]).black, 100, 1))
        #expect(close(compute([-900, -900]).white, 10, 5) && close(compute([-900, -900]).black, 100, 1))
        #expect(close(compute([15, 900]).white, 100, 1) && close(compute([15, 900]).black, 10, 5))
        let blunder = compute(Array(repeating: 15, count: 20) + [-900])
        #expect(close(blunder.white, 50, 5) && close(blunder.black, 100, 1))
        for (loss, target) in [(-50, 76.0), (-135, 54.0), (-435, 20.0)] {
            let game = compute((0..<50).flatMap { _ in [loss, 15] })
            #expect(close(game.white, target, 8) && close(game.black, target, 8), "\(loss)")
        }
    }

    @Test("Marked moves are stepped to in order, and the ends give nil")
    func stepping() {
        let analysis = BLce71aZ.analysis
        #expect(analysis.markedPlies.first == 18)
        #expect(analysis.nextMarked(after: 0) == 18)
        #expect(analysis.nextMarked(after: 18) == 25)
        #expect(analysis.previousMarked(before: 25) == 18)
        #expect(analysis.previousMarked(before: 18) == nil)
        #expect(analysis.nextMarked(after: 61) == nil)
    }

    @Test("A position the game ended on is scored without an engine")
    func finalScores() throws {
        let mated = try #require(Position(fen: "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3"))
        #expect(GameAnalysis.finalScore(of: mated) == .mate(-1))
        let stale = try #require(Position(fen: "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1"))
        #expect(GameAnalysis.finalScore(of: stale) == .centipawns(0))
        #expect(GameAnalysis.finalScore(of: .start) == nil)
    }
}

@Suite("A game pass takes permits")
struct GamePassPermitTests {
    @Test("A settled answer and an opening's name can only be asked for with a permit. A call without one does not compile")
    func signatures() {
        let settled: (EvaluationService) -> (EvaluationPermit, Int) async throws -> Evaluation = EvaluationService.settled
        let named: (OpeningBook) -> (ViewingPermit) -> OpeningName? = OpeningBook.name(for:)
        _ = (settled, named)
    }

    @Test("The files of the pass make no evaluation of their own: each public call in them takes a permit or is arithmetic")
    func sourceScan() throws {
        let review = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Review")
        let pass = try String(contentsOf: review.appendingPathComponent("GamePass.swift"), encoding: .utf8)
        #expect(pass.components(separatedBy: "public func ").count == 2)
        #expect(pass.contains("public func settled(_ permit: EvaluationPermit"))
        let book = try String(contentsOf: review.appendingPathComponent("Openings.swift"), encoding: .utf8)
        #expect(book.components(separatedBy: "public func ").count == 2)
        #expect(book.contains("public func name(for permit: ViewingPermit)"))
        let numbers = try String(contentsOf: review.appendingPathComponent("ReviewNumbers.swift"), encoding: .utf8)
        for word in ["Permit", "evaluate(", "Process", "URL"] { #expect(!numbers.contains(word), "\(word)") }
    }

    @Test("A settled answer is the cloud's one answer, and a permit that has ended gives none")
    func settledAnswer() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let body = #"{"fen":"x","knodes":1,"depth":40,"pvs":[{"moves":"e2e4","cp":31}]}"#
        let service = EvaluationService(cloud: cloud(body: body), engine: Engine(executableURL: URL(fileURLWithPath: "/nonexistent/engine")))
        #expect(try await service.settled(permit).score == .centipawns(31))
        try await startAnotherGame(lock)
        await #expect(throws: EvaluationError.permitEnded) { _ = try await service.settled(permit) }
    }
}

@Suite("Opening names")
struct OpeningBookTests {
    private func record(_ pgn: String) throws -> GameRecord {
        try #require(try PGN.parse(pgn).first)
    }

    private static var tables: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Review/Resources/Openings")
    }

    private static func table(_ letter: String) throws -> String {
        try String(contentsOf: tables.appendingPathComponent(letter + ".tsv"), encoding: .utf8)
    }

    @Test("The bundled book holds every row of the data set")
    func bundled() async throws {
        let book = try #require(await OpeningBook.bundled())
        #expect(book.count == 3865)
    }

    @Test("The index agrees with the data set's own lines, played out on a sample of rows")
    func indexMatchesTables() async throws {
        let book = try #require(await OpeningBook.bundled())
        let index = OpeningBook(index: book.index)
        for letter in ["a", "b", "c", "d", "e"] {
            let rows = try Self.table(letter).split(whereSeparator: \.isNewline).dropFirst()
            let sample = rows.enumerated().filter { $0.offset % 211 == 7 }.map { String($0.element) }
            let played = OpeningBook(tables: ["eco\tname\tpgn\n" + sample.joined(separator: "\n")])
            #expect(played.count == sample.count, "\(letter)")
            for line in played.index.split(whereSeparator: \.isNewline) { #expect(index.index.contains(line + "\n"), "\(line)") }
        }
    }

    @Test("Writes the index from the five tables", .enabled(if: ProcessInfo.processInfo.environment["BEDFORD_WRITE_OPENINGS"] != nil))
    func writeIndex() throws {
        let book = OpeningBook(tables: try ["a", "b", "c", "d", "e"].map(Self.table))
        try book.index.write(to: Self.tables.appendingPathComponent("index.tsv"), atomically: true, encoding: .utf8)
        #expect(book.count == 3865)
    }

    @Test("A game is named by its last named position, by position and not by move order")
    func named() async throws {
        let book = try #require(await OpeningBook.bundled())
        let lock = await openLock()
        let game = try record("1. d4 d5 2. c4 c6 3. Nc3 e6 4. e4 Nd7 5. exd5 cxd5 *")
        let name = try #require(book.name(for: try await viewingPermit(lock, record: game)))
        #expect(name == OpeningName(eco: "D31", name: "Semi-Slav Defense: Marshall Gambit", ply: 7))
        let transposed = try record("1. c4 c6 2. d4 d5 3. Nc3 e6 4. e4 *")
        #expect(book.name(for: try await viewingPermit(lock, record: transposed))?.name == "Semi-Slav Defense: Marshall Gambit")
        #expect(book.name(for: try await viewingPermit(lock, record: try emptyRecord())) == nil)
    }

    @Test("A viewing permit that has ended gets no name")
    func permitEnded() async throws {
        let book = OpeningBook(tables: ["eco\tname\tpgn\nC20\tKing's Pawn Game\t1. e4 e5\n"])
        #expect(book.count == 1)
        let lock = await openLock(policy: .absolute)
        let permit = try await viewingPermit(lock, record: try record("1. e4 e5 2. Nf3 *"))
        #expect(book.name(for: permit) == OpeningName(eco: "C20", name: "King's Pawn Game", ply: 2))
        try await startAnotherGame(lock)
        #expect(book.name(for: permit) == nil)
    }

    @Test("With the absolute rule, a game in progress leaves no permit to ask a name with")
    func gameInProgress() async throws {
        let lock = await openLock(policy: .absolute)
        try await startAnotherGame(lock)
        let game = try record("1. e4 e5 *")
        guard case .failure(.gameInProgress) = await lock.viewingPermit(for: game, at: .now) else {
            Issue.record("a viewing permit was issued beside a game in progress")
            return
        }
    }

    @Test("A game that does not start from the first position, or a row that is not legal, has no name")
    func oddInput() throws {
        let book = OpeningBook(tables: ["eco\tname\tpgn\nA00\tBroken\t1. e5\nC20\tKing's Pawn Game\t1. e4 e5\n"])
        #expect(book.count == 1)
        let start = try #require(Position(fen: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"))
        let odd = try GameRecord(tags: [:], start: start, moves: [])
        #expect(book.name(in: odd) == nil)
    }
}
