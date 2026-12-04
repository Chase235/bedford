import FairPlay
import Foundation
import Lichess
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("The rail's rows")
struct RailSecondLineTests {
    private let now = ContinuousClock.now

    private func row(
        kind: RowKind = .game, words: String = "your move", left: Duration? = nil, realTime: Bool = false,
        playable: Bool = true, ended: Bool = false, mine: Bool = true, mark: StateMark = .ring
    ) -> GameRow {
        GameRow(
            id: "abcd1234", kind: kind, group: .yourMove, mark: mark, opponent: "Danvers", opponentRating: 1800,
            words: words, deadline: left.map { now.advanced(by: $0) }, isRealTime: realTime, position: nil,
            lastMove: nil, side: .white, isYourMove: mine, isPlayable: playable, isEnded: ended)
    }

    private func line(_ row: GameRow) -> String { RailBuilder.secondLine(row, at: now) }

    @Test("A correspondence game reads its words and the time left in days, hours or minutes")
    func correspondence() {
        #expect(line(row(left: .seconds(2 * 86_400 + 4 * 3600))) == "your move · 2d 4h")
        #expect(line(row(words: "their move", left: .seconds(3 * 86_400))) == "their move · 3d 0h")
        #expect(line(row(left: .seconds(5 * 3600 + 40 * 60))) == "your move · 5h 40m")
        #expect(line(row(left: .seconds(42 * 60))) == "your move · 42m")
    }

    @Test("A real-time game reads its clock, with tenths under ten seconds")
    func realTime() {
        #expect(line(row(left: .seconds(11 * 60 + 8), realTime: true, mark: .filledDot)) == "your move · 11:08")
        #expect(line(row(left: .milliseconds(4500), realTime: true, mark: .filledDot)) == "your move · 4.5")
    }

    @Test("A game with no clock reading says only whose move it is")
    func noClock() {
        #expect(line(row()) == "your move")
        #expect(line(row(words: "their move", mine: false)) == "their move")
    }

    @Test("A game that ended says the result and no time")
    func ended() {
        #expect(line(row(words: "1-0 · mate", left: .seconds(3600), ended: true, mark: .dash)) == "1-0 · mate")
        #expect(line(row(words: GameList.vanished, ended: true, mark: .dash)) == "no longer in progress")
    }

    @Test("A game Bedford cannot play says to open it on lichess.org")
    func unplayable() {
        #expect(line(row(left: .seconds(3600), playable: false)) == "Open on lichess.org")
    }

    @Test("A challenge and a seek keep their terms and drop the words the group already says")
    func challengeAndSeek() {
        #expect(line(row(kind: .challenge, words: "challenge · rated · 3 days per move")) == "rated · 3 days per move")
        #expect(line(row(kind: .seek, words: "waiting for an answer · casual · 1 day per move")) == "casual · 1 day per move")
    }

    @Test("A finished game reads its score and how it ended")
    func finished() {
        #expect(line(row(kind: .finished, words: "½-½ · draw", ended: true, mark: .dash)) == "½-½ · draw")
    }

    @Test("A library title is cut to its surnames and a plain one is left alone")
    func surnames() {
        #expect(RailBuilder.surnames("Anderssen, Adolf v Kieseritzky, Lionel") == "Anderssen v Kieseritzky")
        #expect(RailBuilder.surnames("Fischer v Spassky") == "Fischer v Spassky")
    }

    @Test("A screen reader hears the opponent, whose move it is and the time left")
    func speech() {
        #expect(RailSpeech.label(row(left: .seconds(86_400 + 3 * 3600)), now: now) == "Danvers, your move, 1 day 3 hours left")
        #expect(
            RailSpeech.label(row(words: "their move", left: .seconds(5 * 3600 + 40 * 60), mine: false), now: now)
                == "Danvers, their move, 5 hours 40 minutes left")
        #expect(
            RailSpeech.label(row(left: .seconds(11 * 60 + 8), realTime: true, mark: .filledDot), now: now)
                == "Danvers, your move, 11 minutes 8 seconds left")
        #expect(RailSpeech.label(row(left: .seconds(3600), playable: false), now: now) == "Danvers, open on lichess.org")
        #expect(
            RailSpeech.label(row(words: "1-0 · mate", ended: true, mark: .dash), now: now) == "Danvers, finished, 1-0, mate")
    }

    // The model's own rows

    private func started(_ harness: Harness) async -> Harness {
        await harness.model.start()
        _ = await eventually { harness.model.rows.contains { $0.kind == .challenge } }
        return harness
    }

    @Test("The demo's rows take their groups, their numbers and their lines from the model")
    func demoRows() async {
        let harness = await started(.make())
        let content = RailBuilder.content(harness.model, now: harness.now)
        guard case .sections(let sections, let lead) = content.body else { Issue.record("expected sections"); return }
        #expect(lead == nil)
        #expect(sections.map(\.title) == ["Challenges", "Your move", "Waiting"])
        let games = sections.flatMap(\.items).filter { $0.kind == .game }
        #expect(games.count == 8)
        #expect(games.first { $0.id == "dm0rapid" }?.secondLine.hasPrefix("your move · ") == true)
        #expect(games.first { $0.id == "dm7ishid" }?.secondLine == "Open on lichess.org")
        #expect(games.first { $0.id == "dm7ishid" }?.isDimmed == true)
        let numbers = sections.flatMap(\.items).compactMap(\.number)
        #expect(numbers == Array(1...min(9, numbers.count)))
        #expect(sections.first?.items.first?.canAnswer == true)
        #expect(sections.first?.items.first?.number == nil)
    }

    @Test("The active row is the open game, and the list keeps its order")
    func activeRow() async {
        let harness = await started(.make())
        _ = await harness.model.openGame(id: "dm2danve")
        let items = RailBuilder.content(harness.model, now: harness.now).items
        #expect(items.filter(\.isActive).map(\.id) == ["dm2danve"])
    }

    @Test("Watch lists the library by era with the year and whether clock times exist, and no puzzle row")
    func watch() async {
        let harness = await started(.make())
        harness.model.railView = .watch
        let sections = RailBuilder.sections(harness.model, now: harness.now)
        #expect(sections.map(\.title) == ["Before 1900", "1950 to 1999"])
        let items = sections.flatMap(\.items)
        #expect(!items.contains { $0.id == RailBuilder.puzzleRowID || $0.opens == .puzzle })
        #expect(items.map(\.secondLine) == ["1851 · clock times", "1972"])
        #expect(items.allSatisfy { $0.number == nil && $0.mark == nil && $0.opens == .watch })
    }

    @Test("The foot is quiet while the list is fresh and says when it was read once it is stale")
    func foot() async {
        let harness = await started(.make())
        var foot = RailBuilder.foot(harness.model, now: harness.now)
        #expect(foot.name == "Demo")
        #expect(foot.mark == .smallDot)
        #expect(foot.notes.isEmpty)

        harness.clock.advance(by: .seconds(6 * 60))
        foot = RailBuilder.foot(harness.model, now: harness.now)
        #expect(foot.mark == .ring)
        #expect(foot.notes == ["List read 6 minutes ago. Cmd-R reads it again."])
    }

    @Test("A full list of fifty says that Lichess returns fifty at most")
    func fifty() async {
        let harness = await started(.make(fillers: 42))
        let foot = RailBuilder.foot(harness.model, now: harness.now)
        #expect(foot.notes == ["Lichess returns fifty games at most, so some of yours may not show."])
        #expect(RailBuilder.items(harness.model, now: harness.now).filter { $0.kind == .game }.count == 50)
    }

    @Test("Signed out shows one line and the Sign in action, and Watch is one tap away in the overview")
    func signedOut() async {
        let harness = Harness.make(signedIn: false)
        await harness.model.start()
        let rail = RailBuilder.content(harness.model, now: harness.now)
        guard case .message(let message) = rail.body else { Issue.record("expected a message"); return }
        #expect(message.title == "Signed out")
        #expect(message.actions.isEmpty, "the page's card carries Sign in")
        #expect(rail.foot.name == "Signed out")
        #expect(rail.foot.mark == .dash)
        guard case .message(let main) = RailBuilder.overview(harness.model, now: harness.now) else {
            Issue.record("expected a message")
            return
        }
        #expect(main.actions.map(\.action) == [.signIn, .showWatch])
    }

    @Test("No games shows one line in the sidebar and one in the overview")
    func noGames() async {
        let harness = await started(.make(populated: false))
        let rail = RailBuilder.content(harness.model, now: harness.now)
        guard case .sections(let sections, let lead) = rail.body else { Issue.record("expected sections"); return }
        #expect(lead == "No games in progress")
        #expect(sections.isEmpty)
        guard case .message(let main) = RailBuilder.overview(harness.model, now: harness.now) else {
            Issue.record("expected a message")
            return
        }
        #expect(main.title == "No games in progress")
        #expect(main.actions.map(\.action) == [.newGame])
    }

    @Test("A sign-in that is under way and a Lichess that did not answer each have a line")
    func otherSessions() async {
        let harness = await started(.make())
        harness.model.session = .signingIn
        #expect(RailBuilder.message(harness.model, overview: false)?.title == "Signing in")
        harness.model.session = .unreachable
        let message = RailBuilder.message(harness.model, overview: false)
        #expect(message?.title == "Lichess is not answering")
        #expect(message?.actions.map(\.action) == [.tryAgain])
        #expect(RailBuilder.foot(harness.model, now: harness.now).name == "Offline")
    }
}
