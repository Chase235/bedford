import Foundation
import Lichess
import Testing

@Suite("Models")
struct ModelTests {
    private func event(_ name: String) throws -> LichessEvent { try Fixture.decode(LichessEvent.self, name) }
    private func game(_ name: String) throws -> GameStreamEvent { try Fixture.decode(GameStreamEvent.self, name) }

    @Test("gameStart and gameFinish, with a person and with the AI")
    func gameEvents() throws {
        guard case let .gameStart(start) = try event("event-gameStart") else { Issue.record("not a start"); return }
        #expect(start.gameId.count == 8 && start.fullId.count == 12)
        #expect(start.compat?.board == true)
        #expect(start.opponent?.username != nil)

        guard case let .gameStart(ai) = try event("event-gameStart-ai") else { Issue.record("not a start"); return }
        #expect(ai.opponent?.id == nil)
        #expect(ai.opponent?.ai == 1)

        guard case let .gameFinish(finish) = try event("event-gameFinish") else { Issue.record("not a finish"); return }
        #expect(finish.status?.name != nil)
        #expect(finish.lastMove == "e7e5")

        guard case .gameFinish = try event("event-gameFinish-ai") else { Issue.record("not a finish"); return }
    }

    @Test("challenge, canceled and declined")
    func challengeEvents() throws {
        guard case let .challenge(challenge, compat) = try event("event-challenge") else { Issue.record(); return }
        #expect(challenge.timeControl == .unlimited)
        #expect(challenge.challenger.name == "Adriana")
        #expect(challenge.finalColor == "black")
        #expect(compat?.board == true)

        guard case let .challengeCanceled(canceled) = try event("event-challengeCanceled") else { Issue.record(); return }
        #expect(!canceled.id.isEmpty)

        guard case let .challengeDeclined(declined) = try event("event-challengeDeclined") else { Issue.record(); return }
        #expect(declined.declineReasonKey != nil)
        #expect(declined.declineReason != nil)
    }

    @Test("An event of a type Bedford does not know is kept as unknown")
    func unknownEvent() throws {
        let event = try JSONDecoder().decode(LichessEvent.self, from: Data(#"{"type":"somethingNew","x":1}"#.utf8))
        #expect(event == .unknown(type: "somethingNew"))
    }

    @Test("The four game stream lines")
    func gameStream() throws {
        guard case let .gameFull(full) = try game("game-gameFull") else { Issue.record(); return }
        #expect(full.initialFen == "startpos")
        #expect(full.clock?.initial == 300_000 && full.clock?.increment == 0)
        #expect(full.daysPerTurn == nil)
        #expect(full.white.id == "kenneth" && full.black.rating == 662)
        #expect(full.state.moves.isEmpty && full.state.status == "started")

        guard case let .gameState(state) = try game("game-gameState") else { Issue.record(); return }
        #expect(state.moves == "e2e4" && state.wtime == 300_000)
        #expect(state.winner == nil && state.wdraw == nil)

        guard case let .chatLine(chat) = try game("game-chatLine") else { Issue.record(); return }
        #expect(chat.room == "player" && chat.text == "Good luck")

        guard case let .opponentGone(gone) = try game("game-opponentGone") else { Issue.record(); return }
        #expect(gone.gone && gone.claimWinInSeconds == 51)
    }

    @Test("The playing list with a person, the AI and an anonymous opponent")
    func playing() throws {
        let person = try Fixture.decode(PlayingList.self, "playing-user")
        #expect(person.nowPlaying.first?.opponent.username == "Mary")
        #expect(person.nowPlaying.first?.secondsLeft == 300)
        #expect(person.nowPlaying.first?.color == .black)

        let ai = try Fixture.decode(PlayingList.self, "playing-ai")
        #expect(ai.nowPlaying.first?.opponent.ai == 1)
        #expect(ai.nowPlaying.first?.opponent.id == nil)

        let anonymous = try Fixture.decode(PlayingList.self, "playing-anon")
        #expect(anonymous.nbMyTurn == 1)
        #expect(anonymous.nowPlaying.first?.opponent.username == "Anon.")
    }

    @Test("An unlimited game has no secondsLeft")
    func unlimited() throws {
        let json = #"{"nbMyTurn":0,"nowPlaying":[{"color":"white","fen":"x","fullId":"abcdefgh1234","gameId":"abcdefgh","hasMoved":false,"isMyTurn":true,"lastMove":"","opponent":{"id":"a","username":"A","rating":1500},"perf":"correspondence","rated":false,"source":"friend","speed":"correspondence","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"}}]}"#
        let list = try JSONDecoder().decode(PlayingList.self, from: Data(json.utf8))
        #expect(list.nowPlaying[0].secondsLeft == nil)
        #expect(list.nowPlaying[0].lastMove.isEmpty)
    }

    @Test("The account and the challenge a create call returns")
    func accountAndChallenge() throws {
        let account = try Fixture.decode(Account.self, "account")
        #expect(account.id == "bobby" && account.username == "Bobby")
        #expect(account.perfs?["blitz"]?.rating == 1623)
        #expect(account.count?.importedCount != nil || account.count == nil || account.count?.all != nil)

        let challenge = try Fixture.decode(Challenge.self, "challenge-created")
        #expect(challenge.direction == "out")
        #expect(challenge.destUser?.id == "mary")

        #expect(try Fixture.decode(SeekReceipt.self, "seek-receipt").id == "7EtWq30e")
    }

    @Test("Each time control shape of a challenge")
    func timeControls() throws {
        let clock = try JSONDecoder().decode(
            ChallengeTimeControl.self, from: Data(#"{"type":"clock","limit":300,"increment":3,"show":"5+3"}"#.utf8)
        )
        #expect(clock == .clock(limit: 300, increment: 3, show: "5+3"))
        let days = try JSONDecoder().decode(
            ChallengeTimeControl.self, from: Data(#"{"type":"correspondence","daysPerTurn":3}"#.utf8)
        )
        #expect(days == .correspondence(daysPerTurn: 3))
    }

    @Test("Finished games, from the spec example and from a recorded export")
    func finished() throws {
        let example = try Fixture.decode(FinishedGame.self, "finished-example")
        #expect(example.status == "outoftime" && example.winner == .black)
        #expect(example.opening?.eco == "B50")
        #expect(example.players.black.user?.id == "lance5500")

        let recorded = try Fixture.decode(FinishedGame.self, "finished-recorded")
        #expect(recorded.id == "q7ZvsdUF" && recorded.status == "draw")
        #expect(recorded.winner == nil)
        #expect(recorded.players.white.ratingDiff == 4)
        #expect(recorded.opening?.ply == 7)
        #expect(recorded.clocks?.first == 15003)
        #expect(recorded.moves?.hasPrefix("d4 d5") == true)
    }
}
