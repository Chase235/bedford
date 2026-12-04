import FairPlay
import Foundation
import Rules
import Synchronization
import Testing

@testable import Review

// The cloud's own answer for the start position with three lines, recorded on 2026-11-28.
private let startAnswer = """
{"fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","knodes":695524,"depth":75,"pvs":[{"moves":"e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 d2d3 f8c5 e1h1 d7d6","cp":19},{"moves":"d2d4 g8f6 g1f3 e7e6 c2c4 d7d5 b1c3 f8b4 d1a4 b8c6","cp":15},{"moves":"g1f3 d7d5 d2d4 e7e6 c2c4 g8f6 b1c3 f8b4 d1a4 b8c6","cp":14}]}
"""

private let missAnswer = #"{"error":"No cloud evaluation available for that position"}"#

@Suite("Cloud evaluation")
struct CloudTests {
    @Test("An answer is read into lines from White's side, with the castling form understood")
    func parsed() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let log = CloudLog()
        let answer = try #require(try await cloud(body: startAnswer, log: log).evaluate(permit, lines: 3))
        #expect(answer.source == .cloud)
        #expect(answer.depth == 75)
        #expect(answer.score == .centipawns(19))
        #expect(answer.lines.map(\.score) == [.centipawns(19), .centipawns(15), .centipawns(14)])
        #expect(answer.lines[0].moves.count == 10)
        #expect(answer.lines[0].moves[0].uci == "e2e4")
        #expect(answer.lines[0].moves[8].uci == "e1g1")
        let request = try #require(log.requests.first)
        #expect(request.host == "lichess.org")
        #expect(request.path == "/api/cloud-eval")
        let items = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "fen" }?.value == Position.start.fen)
        #expect(items.first { $0.name == "multiPv" }?.value == "3")
    }

    @Test("A mate is read as moves to mate")
    func mate() async throws {
        let mating = try #require(Position(fen: "6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1"))
        let lock = await openLock()
        let permit = try await evaluationPermit(lock, position: mating)
        let body = #"{"fen":"x","knodes":1,"depth":40,"pvs":[{"moves":"d1d8","mate":1}]}"#
        let answer = try #require(try await cloud(body: body).evaluate(permit))
        #expect(answer.score == .mate(1))
        #expect(answer.lines[0].moves.map(\.uci) == ["d1d8"])
    }

    @Test("A 404 is a plain miss and a miss is remembered")
    func miss() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let log = CloudLog()
        let evaluator = cloud(status: 404, body: missAnswer, log: log)
        #expect(try await evaluator.evaluate(permit) == nil)
        #expect(try await evaluator.evaluate(permit) == nil)
        #expect(log.requests.count == 1)
    }

    @Test("Other statuses and unreadable bodies are errors, and nothing is cached for them")
    func failures() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let log = CloudLog()
        await #expect(throws: EvaluationError.cloudStatus(429)) {
            try await cloud(status: 429, body: "", log: log).evaluate(permit)
        }
        await #expect(throws: EvaluationError.cloudUnreadable) {
            try await cloud(body: "not json", log: log).evaluate(permit)
        }
        #expect(log.requests.count == 2)
    }

    @Test("A permit that is no longer valid is refused before any request")
    func refusedPermit() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        try await startAnotherGame(lock)
        let log = CloudLog()
        await #expect(throws: EvaluationError.permitEnded) {
            try await cloud(body: startAnswer, log: log).evaluate(permit)
        }
        #expect(log.requests.isEmpty)
    }

    @Test("A lock that refuses issues no permit, so no request can be made")
    func lockRefuses() async throws {
        let lock = FairPlayLock(policy: .absolute)
        await lock.update(.known(games: [GameInProgress(id: "g", position: .start, isRealTime: false)], truncated: false), at: .now)
        let result = await lock.evaluationPermit(for: .start, in: try emptyRecord(), at: .now)
        guard case .failure(.gameInProgress) = result else {
            Issue.record("expected the lock to refuse")
            return
        }
    }

    @Test("A permit that ends between the request and the answer gets no answer and nothing is cached")
    func endsBetween() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let log = CloudLog()
        let evaluator = cloud(body: startAnswer, log: log) {
            try? await startAnotherGame(lock)
        }
        await #expect(throws: EvaluationError.permitEnded) { try await evaluator.evaluate(permit) }
        #expect(evaluator.cache.count == 0)
    }

    @Test("A cached answer is returned only to a valid permit")
    func cacheBehindThePermit() async throws {
        let lock = await openLock()
        let first = try await evaluationPermit(lock)
        let second = try await evaluationPermit(lock)
        let log = CloudLog()
        let evaluator = cloud(body: startAnswer, log: log)
        _ = try await evaluator.evaluate(first)
        let again = try await evaluator.evaluate(second)
        #expect(again?.depth == 75)
        #expect(log.requests.count == 1)
        try await startAnotherGame(lock)
        await #expect(throws: EvaluationError.permitEnded) { try await evaluator.evaluate(second) }
        #expect(log.requests.count == 1)
    }

    @Test("The cache is emptied when the lock's standing set changes, and a fresh permit asks again")
    func emptiedOnLockChange() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let log = CloudLog()
        let evaluator = cloud(body: startAnswer, log: log)
        let follower = evaluator.emptyOnChanges(of: lock)
        defer { follower.cancel() }
        #expect(await patiently { await lock.listenerCount > 0 })
        _ = try await evaluator.evaluate(permit)
        #expect(evaluator.cache.count == 1)
        try await startAnotherGame(lock)
        #expect(await patiently { evaluator.cache.count == 0 })
        #expect(evaluator.cache.count == 0)
        let fresh = try await evaluationPermit(lock)
        _ = try await evaluator.evaluate(fresh)
        #expect(log.requests.count == 2)
    }

    @Test("Even without the follower, a stale entry is dropped the next time it is read")
    func staleEntryDropped() async throws {
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let log = CloudLog()
        let evaluator = cloud(body: startAnswer, log: log)
        _ = try await evaluator.evaluate(permit)
        try await startAnotherGame(lock)
        let fresh = try await evaluationPermit(lock)
        _ = try await evaluator.evaluate(fresh)
        #expect(log.requests.count == 2)
        #expect(evaluator.cache.count == 1)
    }

    @Test("The transport protocol serves the same request")
    func transport() async throws {
        struct Fake: CloudEvaluationTransport {
            let log: CloudLog
            func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
                log.note(url)
                return (Data(startAnswer.utf8), response(url, status: 200))
            }
        }
        let lock = await openLock()
        let permit = try await evaluationPermit(lock)
        let log = CloudLog()
        let answer = try await CloudEvaluator(transport: Fake(log: log)).evaluate(permit)
        #expect(answer?.score == .centipawns(19))
        #expect(log.requests.count == 1)
    }
}
