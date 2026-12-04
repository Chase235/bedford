import FairPlay
import Foundation
import Lichess
import Review
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("Session and the lock")
struct SessionAndLockTests {
    private func grant(state: String = "s1") -> SignInGrant {
        SignInGrant(code: "code", verifier: "verifier", state: state, expectedState: "s1")
    }

    @Test("The lock's policy is read from one constant, and it is the position rule")
    func policy() async throws {
        #expect(LockSettings.policy == .position)
        let harness = Harness.make(policy: LockSettings.policy)
        #expect(await harness.lock.policy == .position)
    }

    @Test("Every list read tells the lock, with the instant it was read")
    func everyRead() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        let first = try #require(model.lastLockUpdate)
        guard case .known(let games, let truncated) = first.knowledge else { Issue.record("not known"); return }
        #expect(games.count == 8)
        #expect(!truncated)
        #expect(first.learnedAt == model.listStatus.lastRead)

        harness.clock.advance(by: .seconds(40))
        await model.readList(.focus)
        let second = try #require(model.lastLockUpdate)
        #expect(second.learnedAt > first.learnedAt)
        #expect(second.learnedAt == model.listStatus.lastRead)
    }

    @Test("A failed read tells the lock that the list is unknown, and a signed-in player is then refused")
    func failedRead() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        harness.transport.setOffline(true)
        await harness.model.readList(.refresh)
        guard case .unknown? = harness.model.lastLockUpdate?.knowledge else { Issue.record("not unknown"); return }
        let record = try #require(try? PGN.parse("1. e4 *").first)
        let result = await harness.lock.viewingPermit(for: record, at: harness.now)
        guard case .failure(.unknown) = result else { Issue.record("not refused: \(result)"); return }
    }

    @Test("Signing out tells the lock the player is signed out, and signs out through the client")
    func signOut() async throws {
        let harness = Harness.make(isDemo: false)
        let model = harness.model
        await model.start()
        #expect(model.isSignedIn)
        await model.signOut()
        #expect(model.session == .signedOut(notice: nil))
        guard case .signedOut? = model.lastLockUpdate?.knowledge else { Issue.record("not signed out"); return }
        #expect(harness.transport.count(of: "DELETE /api/token") == 1)
        #expect(model.rows.isEmpty)
        #expect(model.surface == .overview)
        #expect(!model.isListTimerRunning)
        let record = try #require(try? PGN.parse("1. e4 *").first)
        if case .failure = await harness.lock.viewingPermit(for: record, at: harness.now) { Issue.record("watch should be open") }
    }

    @Test("Signing in goes signing in, then signed in, and the lock hears of each step")
    func signIn() async throws {
        let harness = Harness.make(populated: false, signedIn: false, signIn: FakeSignIn(result: .success(grant())), isDemo: false)
        let model = harness.model
        await model.start()
        #expect(model.session == .signedOut(notice: nil))
        await model.signIn()
        #expect(model.session == .signedIn(name: "demo"))
        guard case .known? = model.lastLockUpdate?.knowledge else { Issue.record("the list was not told"); return }
        #expect(harness.transport.count(of: "POST /api/token") == 1)
        #expect(model.command(.signOut)?.isAvailable == true)
    }

    @Test("A sign-in whose state does not match is refused in words, and the player stays signed out")
    func stateMismatch() async throws {
        let harness = Harness.make(populated: false, signedIn: false, signIn: FakeSignIn(result: .success(grant(state: "other"))), isDemo: false)
        await harness.model.start()
        await harness.model.signIn()
        guard case .signedOut(let notice) = harness.model.session else { Issue.record("not signed out"); return }
        #expect(notice == "Your Lichess sign-in has ended. Sign in again.")
        guard case .signedOut? = harness.model.lastLockUpdate?.knowledge else { Issue.record("not told"); return }
    }

    @Test("Closing the sheet signs nobody in and says nothing")
    func cancelled() async throws {
        let harness = Harness.make(populated: false, signedIn: false, signIn: FakeSignIn(result: .failure(.cancelled)), isDemo: false)
        await harness.model.start()
        await harness.model.signIn()
        #expect(harness.model.session == .signedOut(notice: nil))
    }

    @Test("A token that has ended returns to signed out and says so")
    func tokenEnded() async throws {
        let harness = Harness.make(populated: false, isDemo: false)
        let model = harness.model
        await model.start()
        await model.endSession(notice: Words.failure(LichessError.unauthorized))
        #expect(model.session == .signedOut(notice: "Your Lichess sign-in has ended. Sign in again."))
    }
}

@MainActor
@Suite("Review and Watch permits")
struct PermitTests {
    private func ended() throws -> LichessEvent {
        try json(LichessEvent.self, """
        {"type":"gameStart","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
        """)
    }

    @Test("A review is refused while a game is in progress, with the reason in words")
    func reviewRefused() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let outcome = await harness.model.openReview(of: "df01legl")
        #expect(outcome == .refused(Words.refusal(.realTimeInProgress, closing: "Review")))
        #expect(harness.model.surface == .overview)
        #expect(harness.model.replay == nil)

        let correspondenceOnly = Harness.make(populated: false)
        let model = correspondenceOnly.model
        await model.start()
        await correspondenceOnly.transport.world.newSeekGame(realTime: false, side: .white)
        let second = await model.openReview(of: "df01legl")
        #expect(second == .refused("Review is closed while any of your games is in progress. It opens when none are. This keeps outside help away from your games."))
    }

    @Test("A watched game is refused while a real-time game is in progress")
    func watchRefused() async throws {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        await model.loadLibrary()
        let outcome = await model.openWatch(id: "a-timed")
        #expect(outcome == .refused("Watch is closed while a real-time game is in progress. It opens when that game ends. This keeps outside help away from your games."))
        #expect(model.surface == .overview)
    }

    @Test("The cloud request goes through the request queue, so it waits its turn")
    func cloudThroughTheQueue() async throws {
        let transport = DemoTransport(clock: TestClock())
        let adapter = QueueCloudTransport(queue: RequestQueue(transport: transport, clock: TestClock()))
        let url = try #require(URL(string: "https://lichess.org/api/cloud-eval?fen=x"))
        let (_, response) = try await adapter.get(url)
        #expect(response.statusCode == 404)
        #expect(transport.requests == ["GET /api/cloud-eval"])
    }

    @Test("Every refusal is one plain line that says what to do")
    func words() {
        let all: [Refusal] = [
            .unknown("the last read failed"), .unknown("signed out"), .stale, .truncatedList, .unreadablePosition,
            .gameInProgress, .realTimeInProgress, .standingPosition,
        ]
        for refusal in all {
            let line = Words.refusal(refusal, closing: "Review")
            #expect(!line.contains("\n"))
            #expect(line.hasSuffix("."))
            #expect(!line.contains("—") && !line.contains("→") && !line.lowercased().contains("signals"))
        }
        #expect(Words.refusal(.stale, closing: "The evaluation").hasPrefix("The list of your games is out of date"))
    }

    @Test("With nothing in progress a finished game opens in Review, at its last move")
    func reviewOpens() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        let outcome = await model.openReview(of: "df01legl")
        #expect(outcome == .opened)
        #expect(model.surface == .review("df01legl"))
        let state = try #require(model.replay)
        #expect(state.plyCount == 13)
        #expect(state.ply == 13)
        #expect(state.board.position.isCheckmate)
        #expect(state.statusLine == "Review. Left and Right step through the game.")
        await model.step(.back)
        #expect(model.replay?.ply == 12)
        #expect(model.replay?.statusLine == "Review. Move 12 of 13.")
        await model.step(.start)
        #expect(model.replay?.ply == 0)
        await model.step(.end)
        #expect(model.replay?.ply == 13)
        #expect(model.replay?.evaluation == nil)
    }

    @Test("Every finished game in the demo reads into a record that ends as it says")
    func demoFinishedGames() async throws {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        for seed in DemoData.finished {
            let game = try #require(harness.model.list.finished[seed.id], "\(seed.id)")
            let record = try #require(AppModel.record(from: game), "\(seed.id)")
            #expect(record.moves.count == seed.moves.split(separator: " ").count)
            if seed.status == "mate" { #expect(record.positions.last?.isCheckmate == true, "\(seed.id)") }
        }
    }

    @Test("An evaluation is asked for, and only then, and is withdrawn the moment a game starts")
    func evaluationWithdrawn() async throws {
        let asked = Journal()
        let cloud = CloudEvaluator(fetch: { url in
            asked.add(url.absoluteString)
            return DemoEvaluation.reply(for: url)
        })
        let harness = Harness.make(policy: .lichess, populated: false, cloud: cloud)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.step(.back)
        #expect(model.replay?.evaluation == nil)
        #expect(asked.entries.isEmpty)

        await model.requestEvaluation()
        #expect(await eventually { model.replay?.evaluation != nil })
        #expect(asked.entries.count == 1)
        #expect(model.replay?.evaluation?.source == .cloud)

        await model.handle(try ended())
        #expect(model.replay?.evaluation == nil)
        #expect(model.replay?.evaluationLine == Words.evaluationWithdrawn(listIsOld: false))
        #expect(model.replay != nil)
        #expect(model.replay?.isEvaluating == false)
    }

    @Test("Under the absolute rule a game that starts closes Review as well")
    func gameStartClosesReview() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.requestEvaluation()
        await model.handle(try ended())
        #expect(model.replay == nil)
        #expect(model.surface == .overview)
        #expect(model.notice == "Review is closed while any of your games is in progress. It opens when none are. This keeps outside help away from your games.")
    }

    @Test("An evaluation request that the lock refuses says why in one line")
    func evaluationRefused() async throws {
        let harness = Harness.make(policy: .lichess, populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.handle(try ended())
        await model.requestEvaluation()
        #expect(model.replay?.evaluation == nil)
        #expect(model.replay?.evaluationLine == "The evaluation is closed while any of your games is in progress. It opens when none are. This keeps outside help away from your games.")
    }

    @Test("Watch opens signed out, and its two scales follow spec")
    func watchScales() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        let model = harness.model
        await model.start()
        await model.loadLibrary()
        #expect(model.library.map(\.id) == ["a-timed", "b-plain"])
        #expect(model.library.first?.era == "Before 1900")
        #expect(await model.openWatch(id: "a-timed") == .opened)
        let timed = try #require(model.replay?.watch)
        #expect(timed.hasClocks)
        #expect(timed.kindLine == "Clock times from the broadcast")
        #expect(await model.openWatch(id: "b-plain") == .opened)
        let plain = try #require(model.replay?.watch)
        #expect(!plain.hasClocks)
        #expect(plain.kindLine == "No move times were recorded")
        #expect(plain.speedLabel == "One move every 2 seconds")
        #expect(model.replay?.detail == "Fischer v Spassky, 1972")
        await model.setWatchSpeed(1)
        #expect(model.replay?.watch?.speedLabel == "4 moves a second")
        await model.setWatchSpeed(0)
        #expect(model.replay?.watch?.speedLabel == "One move every 8 seconds")
    }

    @Test("The slider's scales: nine stops of real time, six beats, and the slowest and fastest ends")
    func paceScales() {
        #expect(PaceScale.multiplierStops == [1, 2, 4, 8, 16, 32, 64, 128, 256])
        #expect(PaceScale.multiplier(at: 0) == 1)
        #expect(PaceScale.multiplier(at: 1) == 256)
        #expect(PaceScale.multiplier(at: 0.5) == 16)
        #expect(PaceScale.pace(at: 0.26, hasClocks: true) == .realTime(multiplier: 4))
        #expect(PaceScale.secondsPerMove(at: 0) == 8)
        #expect(PaceScale.secondsPerMove(at: 1) == 0.25)
        #expect(abs(PaceScale.secondsPerMove(at: PaceScale.defaultPosition) - 2) < 1e-9)
        #expect(PaceScale.pace(at: PaceScale.defaultPosition, hasClocks: false) == .beat(secondsPerMove: 2))
        #expect(PaceScale.pace(at: 1, hasClocks: false) == .beat(secondsPerMove: 0.25))
        #expect(PaceScale.snapped(0.43, hasClocks: false) == 0.4)
    }
}
