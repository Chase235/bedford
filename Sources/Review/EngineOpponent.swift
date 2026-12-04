import FairPlay
import Foundation
import Rules

/// One of eight strengths for the engine as an opponent, set through Stockfish's own Skill Level.
public struct EngineLevel: Sendable, Hashable {
    public static let range = 1...8
    public let number: Int

    public init?(_ number: Int) {
        guard Self.range.contains(number) else { return nil }
        self.number = number
    }

    /// The machine's name beside the board.
    public var name: String { "Stockfish, level \(number)" }

    // Lichess's table for its own eight levels, with skills 0, 1 and 2 where it uses -9, -5 and -1, which only
    // Fairy-Stockfish has.
    var skill: Int { [0, 1, 2, 3, 7, 11, 16, 20][number - 1] }
    var moveTime: Int { [50, 100, 150, 200, 300, 400, 500, 1000][number - 1] }
    var depth: Int { [5, 5, 5, 5, 5, 8, 13, 22][number - 1] }
}

/// Stockfish as the other side of a game on this Mac. It runs only under a practice permit and ends with it.
///
/// One thing is read from the engine, the move it plays. Scores and lines are never parsed, so nothing here can
/// show an evaluation, a hint or a best move for the player's side.
public actor EngineOpponent {
    public nonisolated let permit: PracticePermit
    public nonisolated let level: EngineLevel
    public nonisolated var name: String { level.name }

    public static let missingWords =
        "No engine is installed. Install Stockfish with Homebrew, or put it in Bedford's support folder, to play it on this Mac."

    private struct Waiting {
        let id: Int
        let prefix: String
        let continuation: CheckedContinuation<String?, Never>
        let timer: Task<Void, Never>
    }

    private let executableURL: URL
    private let patience: Duration
    private var process: EngineProcess?
    private var reader: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var waiting: Waiting?
    private var waits = 0
    private var tail: Task<Move?, Never>?
    private var searching = false
    private var ended = false

    public init(permit: PracticePermit, level: EngineLevel, executableURL: URL) {
        self.init(permit: permit, level: level, executableURL: executableURL, patience: .seconds(10))
    }

    init(permit: PracticePermit, level: EngineLevel, executableURL: URL, patience: Duration) {
        self.permit = permit
        self.level = level
        self.executableURL = executableURL
        self.patience = patience
    }

    deinit { process?.kill() }

    var isRunning: Bool { process?.isRunning ?? false }
    var processIdentifier: Int32? { process.map(\.processIdentifier) }

    /// The engine's move after `moves`, or nil once the permit has ended, the engine is gone or it gave no legal move.
    public func reply(start: Position, moves: [Move]) async -> Move? {
        guard !ended, permit.isValid else { return nil }
        if searching { process?.send("stop") }
        let previous = tail
        let task = Task { [weak self] () -> Move? in
            _ = await previous?.value
            return await self?.search(start: start, moves: moves)
        }
        tail = task
        return await task.value
    }

    /// Ends the process for good.
    public func end() {
        ended = true
        watcher?.cancel()
        watcher = nil
        killProcess()
    }

    private func search(start: Position, moves: [Move]) async -> Move? {
        guard !ended, permit.isValid else { return nil }
        var position = start
        for move in moves {
            guard let next = position.applying(move) else { return nil }
            position = next
        }
        guard !position.legalMoves().isEmpty else { return nil }
        if process == nil {
            guard await launch() else {
                killProcess()
                return nil
            }
        }
        guard let process, !ended, permit.isValid else { return nil }
        var command = "position fen \(start.fen)"
        if !moves.isEmpty { command += " moves " + moves.map(\.uci).joined(separator: " ") }
        process.send(command)
        process.send("go movetime \(level.moveTime) depth \(level.depth)")
        searching = true
        let line = await expect("bestmove")
        searching = false
        guard let line, !ended, permit.isValid else { return nil }
        let words = line.split(separator: " ")
        guard words.count >= 2 else { return nil }
        return UCI.normalize(String(words[1]), in: position)
    }

    private func launch() async -> Bool {
        guard let child = try? EngineProcess(executableURL: executableURL) else { return false }
        process = child
        reader = Task { [weak self] in
            for await line in child.lines { await self?.handle(line) }
            await self?.exited(child)
        }
        let permit = self.permit
        watcher = Task { [weak self] in
            await permit.untilEnded()
            guard !Task.isCancelled else { return }
            await self?.end()
        }
        child.send("uci")
        guard await expect("uciok") != nil else { return false }
        child.send("setoption name Threads value 1")
        child.send("setoption name Hash value 16")
        child.send("setoption name Skill Level value \(level.skill)")
        child.send("isready")
        return await expect("readyok") != nil
    }

    private func expect(_ prefix: String) async -> String? {
        guard process != nil else { return nil }
        waits += 1
        let id = waits
        let limit = patience
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let timer = Task { [weak self] in
                try? await Task.sleep(for: limit)
                await self?.expired(id)
            }
            waiting = Waiting(id: id, prefix: prefix, continuation: continuation, timer: timer)
        }
    }

    private func expired(_ id: Int) {
        guard waiting?.id == id else { return }
        killProcess()
    }

    private func resolve(_ line: String?) {
        guard let pending = waiting else { return }
        waiting = nil
        pending.timer.cancel()
        pending.continuation.resume(returning: line)
    }

    private func handle(_ line: String) {
        guard let pending = waiting, line.hasPrefix(pending.prefix) else { return }
        resolve(line)
    }

    private func exited(_ child: EngineProcess) {
        guard process === child else { return }
        process = nil
        reader = nil
        searching = false
        resolve(nil)
    }

    private func killProcess() {
        let child = process
        process = nil
        reader?.cancel()
        reader = nil
        searching = false
        resolve(nil)
        child?.kill()
    }
}
