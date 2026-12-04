import FairPlay
import Foundation
import Rules
import Synchronization

#if os(macOS)
/// The child process and its two pipes. It is killed when this object goes, and the engine also quits when its
/// input closes, so a parent that dies without cleaning up leaves nothing running.
final class EngineProcess: @unchecked Sendable {
    private let process = Process()
    private let input: FileHandle
    let lines: AsyncStream<String>

    private final class Buffer: Sendable {
        let data = Mutex(Data())
    }

    init(executableURL: URL) throws {
        let stdin = Pipe(), stdout = Pipe()
        process.executableURL = executableURL
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        input = stdin.fileHandleForWriting
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)

        let (stream, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .unbounded)
        lines = stream
        let buffer = Buffer()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
                return
            }
            let ready: [String] = buffer.data.withLock { data in
                data.append(chunk)
                var found: [String] = []
                while let end = data.firstIndex(of: 10) {
                    found.append(String(decoding: data[data.startIndex..<end], as: UTF8.self))
                    data.removeSubrange(data.startIndex...end)
                }
                return found
            }
            for line in ready { continuation.yield(line) }
        }
        process.terminationHandler = { _ in continuation.finish() }
        try process.run()
    }

    var isRunning: Bool { process.isRunning }
    var processIdentifier: Int32 { process.processIdentifier }

    func send(_ command: String) {
        try? input.write(contentsOf: Data((command + "\n").utf8))
    }

    func closeInput() {
        try? input.close()
    }

    func kill() {
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
        closeInput()
    }

    deinit { kill() }
}
#else
/// iOS starts no child process, so the engine is never found there and every launch fails cleanly.
final class EngineProcess: @unchecked Sendable {
    private struct Unavailable: Error {}
    let lines = AsyncStream<String> { $0.finish() }

    init(executableURL: URL) throws { throw Unavailable() }

    var isRunning: Bool { false }
    var processIdentifier: Int32 { 0 }
    func send(_ command: String) {}
    func closeInput() {}
    func kill() {}
}
#endif

/// No Stockfish was found where Bedford looks.
public struct EngineNotFound: Error, Sendable, Hashable {
    public let searched: [URL]

    public var words: String {
        "No engine is installed. Install Stockfish with Homebrew, or put it in Bedford's support folder, to evaluate positions the cloud does not hold."
    }
}

extension Engine {
    /// The first Stockfish among the app's support folder, then the two usual Homebrew places, that is a file the
    /// user can run. Finding one gives no way to evaluate: the engine still answers only to an evaluation permit.
    public static func locate(
        supportFolder: URL,
        isExecutable: @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Result<URL, EngineNotFound> {
        let candidates = [
            supportFolder.appendingPathComponent("engine"),
            supportFolder.appendingPathComponent("stockfish"),
            URL(fileURLWithPath: "/opt/homebrew/bin/stockfish"),
            URL(fileURLWithPath: "/usr/local/bin/stockfish"),
        ]
        if let found = candidates.first(where: { isExecutable($0.path) }) { return .success(found) }
        return .failure(EngineNotFound(searched: candidates))
    }
}

/// A Stockfish child process. It ends when its permit does.
public actor Engine {
    private struct Search {
        let id: Int
        let permit: EvaluationPermit
        let position: Position
        let expectedLines: Int
        let continuation: AsyncThrowingStream<Evaluation, Error>.Continuation
        var started = false
        var lines: [Int: EvaluationLine] = [:]
    }

    private struct Expectation {
        let id: Int
        let prefix: String
        let continuation: CheckedContinuation<Void, Error>
        let timer: Task<Void, Never>
    }

    private let executableURL: URL
    private let handshakeTimeout: Duration
    private var process: EngineProcess?
    private var reader: Task<Void, Never>?
    private var expectation: Expectation?
    private var search: Search?
    private var runner: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var generation = 0
    private var expectations = 0
    private var searching = false
    private var multiPV = 1
    /// How many evaluations have gone to a reader, for tests that wait on one.
    private(set) var delivered = 0

    public init(executableURL: URL) {
        self.init(executableURL: executableURL, handshakeTimeout: .seconds(10))
    }

    init(executableURL: URL, handshakeTimeout: Duration) {
        self.executableURL = executableURL
        self.handshakeTimeout = handshakeTimeout
    }

    deinit {
        search?.continuation.finish()
        process?.kill()
    }

    var isRunning: Bool { process?.isRunning ?? false }
    var processIdentifier: Int32? { process.map(\.processIdentifier) }

    /// Analyses the permit's position until the caller stops reading, calls `stop`, or the permit ends. A newer
    /// call ends the older one's stream. A permit that ends finishes the stream with `EvaluationError.permitEnded`.
    public func evaluate(_ permit: EvaluationPermit, lines: Int = 1) -> AsyncThrowingStream<Evaluation, Error> {
        let (raw, continuation) = AsyncThrowingStream.makeStream(
            of: Evaluation.self, throwing: Error.self, bufferingPolicy: .bufferingNewest(1)
        )
        let stream = ValidAtDelivery.wrap(raw, permit: permit)
        let position = permit.position
        guard permit.isValid else {
            stop()
            continuation.finish(throwing: EvaluationError.permitEnded)
            return stream
        }
        guard Position(fen: position.fen) != nil, !position.legalMoves().isEmpty else {
            stop()
            continuation.finish(throwing: EvaluationError.positionRefused)
            return stream
        }
        finishSearch(nil)
        generation += 1
        let id = generation
        let wanted = min(max(lines, 1), 5)
        search = Search(
            id: id, permit: permit, position: position,
            expectedLines: min(wanted, position.legalMoves().count), continuation: continuation
        )
        continuation.onTermination = { [weak self] _ in
            Task { await self?.consumerLeft(id) }
        }
        let previous = runner
        runner = Task { [weak self] in
            await previous?.value
            await self?.run(id: id, lines: wanted)
        }
        return stream
    }

    /// Ends the analysis and the process.
    public func stop() {
        generation += 1
        finishSearch(nil)
        killProcess()
    }

    private func consumerLeft(_ id: Int) {
        guard search?.id == id else { return }
        stop()
    }

    private func run(id: Int, lines: Int) async {
        do {
            try await prepare(id: id, lines: lines)
        } catch {
            if search?.id == id {
                finishSearch(error)
                killProcess()
            }
            return
        }
        guard let active = search, active.id == id, let process else { return }
        guard active.permit.isValid else {
            finishSearch(EvaluationError.permitEnded)
            killProcess()
            return
        }
        search?.started = true
        process.send("position fen \(active.position.fen)")
        process.send("go infinite")
        searching = true
        let permit = active.permit
        watcher = Task { [weak self] in
            await permit.untilEnded()
            guard !Task.isCancelled else { return }
            await self?.permitEnded(id)
        }
    }

    private func permitEnded(_ id: Int) {
        guard let active = search, active.id == id, !active.permit.isValid else { return }
        finishSearch(EvaluationError.permitEnded)
        killProcess()
    }

    private func prepare(id: Int, lines: Int) async throws {
        if process == nil { try await launch() }
        guard search?.id == id, let process else { return }
        process.send("stop")
        if searching {
            try await expect("bestmove")
            searching = false
        }
        if multiPV != lines {
            process.send("setoption name MultiPV value \(lines)")
            multiPV = lines
        }
    }

    private func launch() async throws {
        let child: EngineProcess
        do { child = try EngineProcess(executableURL: executableURL) } catch { throw EvaluationError.engineLaunchFailed }
        process = child
        searching = false
        multiPV = 1
        reader = Task { [weak self] in
            for await line in child.lines { await self?.handle(line) }
            await self?.ended(child)
        }
        child.send("uci")
        try await expect("uciok")
        let threads = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        child.send("setoption name Threads value \(threads)")
        child.send("setoption name Hash value 64")
        child.send("isready")
        try await expect("readyok")
    }

    private func expect(_ prefix: String) async throws {
        guard process != nil else { throw EvaluationError.engineExited }
        expectations += 1
        let id = expectations
        let limit = handshakeTimeout
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let timer = Task { [weak self] in
                try? await Task.sleep(for: limit)
                await self?.expired(id)
            }
            expectation = Expectation(id: id, prefix: prefix, continuation: continuation, timer: timer)
        }
    }

    private func expired(_ id: Int) {
        guard expectation?.id == id else { return }
        resolveExpectation(throwing: EvaluationError.engineTimedOut)
        killProcess()
    }

    private func resolveExpectation(throwing error: Error?) {
        guard let pending = expectation else { return }
        expectation = nil
        pending.timer.cancel()
        if let error { pending.continuation.resume(throwing: error) } else { pending.continuation.resume() }
    }

    private func handle(_ line: String) {
        if let pending = expectation, line.hasPrefix(pending.prefix) {
            resolveExpectation(throwing: nil)
            if pending.prefix == "bestmove" { return }
        }
        if line.hasPrefix("bestmove") {
            searching = false
            return
        }
        guard var active = search, active.started, let info = EngineInfo(line),
              info.index >= 1, info.index <= active.expectedLines,
              let result = info.line(from: active.position)
        else { return }
        guard active.permit.isValid else {
            finishSearch(EvaluationError.permitEnded)
            killProcess()
            return
        }
        active.lines[info.index] = result
        search = active
        guard info.index == active.expectedLines, let best = active.lines[1] else { return }
        let shown = (1...active.expectedLines).compactMap { active.lines[$0] }
        active.continuation.yield(Evaluation(score: best.score, depth: info.depth, lines: shown, source: .engine))
        delivered += 1
    }

    private func ended(_ child: EngineProcess) {
        guard process === child else { return }
        process = nil
        reader = nil
        searching = false
        resolveExpectation(throwing: EvaluationError.engineExited)
        if search != nil { finishSearch(EvaluationError.engineExited) }
    }

    private func finishSearch(_ error: Error?) {
        watcher?.cancel()
        watcher = nil
        guard let finished = search else { return }
        search = nil
        if let error { finished.continuation.finish(throwing: error) } else { finished.continuation.finish() }
    }

    private func killProcess() {
        let child = process
        process = nil
        reader?.cancel()
        reader = nil
        searching = false
        resolveExpectation(throwing: EvaluationError.engineExited)
        child?.kill()
    }
}
