import FairPlay
import Foundation
import Rules
import Testing

@testable import Review

/// Names that mark an analysis path, and the files that may hold them because every public call in them takes a permit.
private let marks = ["cloud-eval", "stockfish", "EvaluationCache"]
private let permitFiles: Set<String> = [
    "Review/CloudEvaluator.swift", "Review/Engine.swift", "Review/EvaluationService.swift", "Review/EngineOpponent.swift",
]
/// The permit each of those files takes. The engine as an opponent runs under the practice permit and no other.
private let permitTaken = ["Review/EngineOpponent.swift": "PracticePermit"]

/// Files under `root` that hold a mark and are not in `allowed`, as paths below `root`.
private func strays(under root: URL, allowed: Set<String>) throws -> [String] {
    var found: [String] = []
    for relative in try FileManager.default.subpathsOfDirectory(atPath: root.path) where !allowed.contains(relative) {
        let file = root.appendingPathComponent(relative)
        guard let text = try? String(contentsOf: file, encoding: .utf8).lowercased() else { continue }
        if marks.contains(where: { text.contains($0.lowercased()) }) { found.append(relative) }
    }
    return found.sorted()
}

private var sources: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")
}

@Suite("Review takes permits")
struct PermitTests {
    @Test("The Stockfish process, the cloud evaluation request and a cache read can only be built with an evaluation permit. A call without one does not compile")
    func evaluationNeedsAPermit() async throws {
        // Each assignment fixes the whole signature. Dropping the permit or adding a way round it stops the build.
        let cloudCall: (CloudEvaluator) -> (EvaluationPermit, Int) async throws -> Evaluation? = CloudEvaluator.evaluate
        let engineCall: (Engine, EvaluationPermit, Int) async -> AsyncThrowingStream<Evaluation, Error> = {
            await $0.evaluate($1, lines: $2)
        }
        let serviceCall: (EvaluationService) -> (EvaluationPermit, Int) -> AsyncThrowingStream<Evaluation, Error> =
            EvaluationService.evaluate
        let cacheRead: (EvaluationCache) -> (EvaluationPermit, Int) -> EvaluationCache.Lookup = EvaluationCache.read
        _ = (cloudCall, engineCall, serviceCall, cacheRead)

        // And a permit is not something this module can make: it holds one only if the lock issued it.
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let cache = EvaluationCache()
        guard case .miss = cache.read(permit, lines: 1) else {
            Issue.record("an empty cache answered")
            return
        }
        try await startAnotherGame(lock)
        cache.store(nil, for: permit, lines: 1)
        #expect(cache.count == 0, "an ended permit stores nothing")
        guard case .miss = cache.read(permit, lines: 1) else {
            Issue.record("an ended permit read the cache")
            return
        }
    }

    @Test("Opening a finished game or a library game can only be built with a viewing permit")
    func viewingNeedsAPermit() async throws {
        let open: (ViewingPermit, FairPlayLock) -> PGNPlayer = PGNPlayer.init(permit:lock:)
        let openAt: (ViewingPermit, FairPlayLock, any PlaybackClock) -> PGNPlayer = PGNPlayer.init(permit:lock:clock:)
        _ = (open, openAt)
        let lock = await openLock()
        let record = try shuffleRecord(plies: 4)
        let permit = try await viewingPermit(lock, record: record)
        let player = PGNPlayer(permit: permit, lock: lock)
        #expect(player.record == record)
        // A game on the board elsewhere closes the library.
        try await startAnotherGame(lock)
        #expect(await player.forward() == nil)
        #expect(await player.stopReason == .permitEnded)
    }

    @Test("A source scan finds cloud-eval, stockfish and the evaluation cache's type name only inside Review's permit-taking files")
    func sourceScan() throws {
        #expect(try strays(under: sources, allowed: permitFiles) == [])
        for file in permitFiles {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            let permit = permitTaken[file] ?? "EvaluationPermit"
            #expect(text.contains(permit), "\(file) takes the permit")
            if permit == "PracticePermit" {
                #expect(text.contains("init(permit: PracticePermit"), "\(file) is built with the permit")
                #expect(!text.contains("EvaluationPermit") && !text.contains("EngineInfo"), "\(file) reads no evaluation")
            }
        }
        let found = try permitFiles.flatMap { file -> [String] in
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8).lowercased()
            return marks.filter { text.contains($0.lowercased()) }
        }
        #expect(Set(found) == Set(marks), "the scan looks for names that really live in the permit files")
    }

    @Test("The scan fails when a fixture file adds one of the names elsewhere")
    func scanCatchesAStray() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let review = root.appendingPathComponent("Review"), other = root.appendingPathComponent("Game")
        try FileManager.default.createDirectory(at: review, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try "let url = \"/api/cloud-eval\"".write(to: review.appendingPathComponent("Engine.swift"), atomically: true, encoding: .utf8)
        try "struct Harmless {}".write(to: other.appendingPathComponent("Clean.swift"), atomically: true, encoding: .utf8)
        #expect(try strays(under: root, allowed: ["Review/Engine.swift"]) == [])
        for (index, name) in marks.enumerated() {
            let file = other.appendingPathComponent("Sneaky\(index).swift")
            try "// \(name)\nstruct S\(index) {}".write(to: file, atomically: true, encoding: .utf8)
            #expect(try strays(under: root, allowed: ["Review/Engine.swift"]) == ["Game/Sneaky\(index).swift"])
            try FileManager.default.removeItem(at: file)
        }
        try "let x = \"Stockfish\"".write(to: other.appendingPathComponent("Loud.swift"), atomically: true, encoding: .utf8)
        #expect(try strays(under: root, allowed: ["Review/Engine.swift"]) == ["Game/Loud.swift"], "the match ignores case")
    }
}
