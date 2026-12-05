import FairPlay
import Foundation
import Game
import Review
import Rules

extension EngineOpponent: PracticeOpponent {}

/// Builds the machine's side of an engine game. Each opponent takes the practice permit it runs under.
protocol PracticeOpponentMaker: Sendable {
    /// Why no opponent can be built on this Mac, in words, or nil.
    var missing: String? { get }
    func make(_ permit: PracticePermit, level: EngineLevel) -> any PracticeOpponent
}

/// The engine Review already finds: Bedford's support folder first, then Homebrew.
struct InstalledEngineMaker: PracticeOpponentMaker {
    let url: URL

    var missing: String? {
        FileManager.default.isExecutableFile(atPath: url.path) ? nil : EngineOpponent.missingWords
    }

    func make(_ permit: PracticePermit, level: EngineLevel) -> any PracticeOpponent {
        EngineOpponent(permit: permit, level: level, executableURL: url)
    }
}

/// The demo's and the tests' machine: recorded replies, then any legal move, at once. No process runs.
struct RecordedOpponentMaker: PracticeOpponentMaker {
    static let replies = ["e5", "Nc6", "a6", "Nf6", "Be7", "b5", "d6", "O-O"]

    var missing: String? { nil }

    func make(_ permit: PracticePermit, level: EngineLevel) -> any PracticeOpponent {
        InstantOpponent(permit: permit, name: level.name, recorded: Self.replies)
    }
}

enum EngineGameWords {
    static let badLevel = "Pick a level from 1 to 8."
    static let twoPlayers = "Both sides are played on this Mac now."
    static let failed = "The engine stopped answering. " + twoPlayers
    static let reached = "This position is close to one in a game of yours, so the engine stopped. " + twoPlayers

    private static func gameStands(_ refusal: Refusal) -> Bool {
        switch refusal {
        case .gameInProgress, .realTimeInProgress, .standingPosition: true
        case .unknown, .stale, .truncatedList, .unreadablePosition: false
        }
    }

    /// For the New game form, before a game.
    static func closed(_ refusal: Refusal) -> String {
        gameStands(refusal)
            ? "The engine is closed while a game of yours is in progress."
            : "Bedford cannot tell that no game of yours is in progress, so the engine is closed. \(Words.readStep.capitalizedFirst)."
    }

    /// For the status line, when the engine is ended under a game.
    static func ended(_ refusal: Refusal) -> String {
        gameStands(refusal)
            ? "A game of yours is in progress, so the engine was ended. " + twoPlayers
            : "Bedford cannot tell that no game of yours is in progress, so the engine was ended. " + twoPlayers
    }
}

extension AppModel {
    var practiceMaker: any PracticeOpponentMaker {
        practiceMakerOverride ?? (isDemo ? RecordedOpponentMaker() : InstalledEngineMaker(url: Self.engineURL()))
    }

    /// Why the engine cannot be played now, in words, or nil. No permit is kept: starting a game asks again.
    public func engineGameRefusal() async -> String? {
        if let words = practiceMaker.missing { return words }
        await refreshListIfStale()
        if case .failure(let refusal) = await lock.practicePermit(at: clock.now()) {
            return EngineGameWords.closed(refusal)
        }
        return nil
    }

    /// The home's "Play the computer": a game against the engine at New game's default level, the colors drawn at
    /// random. A refusal stays on the home as its notice.
    @discardableResult
    public func playComputer() async -> String? {
        guard let words = await openEngineGame(level: NewGameForm().aiLevel, side: services.coin()) else { return nil }
        if case .signedOut = session { session = .signedOut(notice: words) }
        return words
    }

    /// Opens a game against the engine on this Mac, or returns why it stays closed.
    @discardableResult
    public func openEngineGame(level number: Int, side: Side) async -> String? {
        guard let level = EngineLevel(number) else { return EngineGameWords.badLevel }
        if asksBeforeLeaving({ [self] in _ = await openEngineGame(level: number, side: side) }) { return nil }
        let maker = practiceMaker
        if let words = maker.missing { return words }
        await readListAndWait(.permit)
        if let words = await engineGameRefusal() { return words }
        openGeneration += 1
        let mine = openGeneration
        let swap = await swapBoard()
        defer { swap.end() }
        // Closing a game changes what the lock holds, so the permit the engine runs under is asked for after it.
        let permit: PracticePermit
        switch await lock.practicePermit(at: clock.now()) {
        case .success(let granted): permit = granted
        case .failure(let refusal): return EngineGameWords.closed(refusal)
        }
        guard mine == openGeneration else { return nil }
        let game = PracticeGame(opponent: maker.make(permit, level: level), playerSide: side) { [weak self] end in
            await self?.practiceNext(after: end, level: level) ?? .twoPlayers(PracticeGame.endedWords)
        }
        localCount += 1
        let id = "local-\(localCount)"
        follow(game, id: id, isLocal: true, side: side)
        surface = .game(id)
        return nil
    }

    /// The engine has been ended. A permit that only aged is asked for again on a fresh list, and anything else
    /// leaves the game to two players.
    func practiceNext(after end: PracticeEnd, level: EngineLevel) async -> PracticeNext {
        if end == .standingPosition { return .twoPlayers(EngineGameWords.reached) }
        guard end == .permitEnded else { return .twoPlayers(EngineGameWords.failed) }
        await refreshListIfStale()
        switch await lock.practicePermit(at: clock.now()) {
        case .success(let permit): return .goOn(practiceMaker.make(permit, level: level))
        case .failure(let refusal): return .twoPlayers(EngineGameWords.ended(refusal))
        }
    }

    /// The snapshot's engine game: three moves of a recorded opening against the demo's machine.
    func showEngineGameDemo() async -> Bool {
        guard await openEngineGame(level: 3, side: .white) == nil else { return false }
        for (index, san) in ["e4", "Nf3", "Bb5"].enumerated() {
            guard await Snapshot.settle({ self.play?.plyCount == index * 2 }),
                  let move = play?.board.position.move(san: san)
            else { return false }
            await place(move)
        }
        return await Snapshot.settle { self.play?.plyCount == 6 }
    }
}
