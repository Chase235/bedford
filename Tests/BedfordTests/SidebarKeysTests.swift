import AppKit
import Foundation
import Testing

@testable import BedfordApp

@MainActor
private func started(rows: Int = 218, height: CGFloat = 924) async -> (Harness, RailPanel) {
    let harness = Harness.make()
    await harness.model.start()
    _ = await eventually { harness.model.rows.contains { $0.kind == .challenge } }
    let panel = RailPanel(model: harness.model)
    panel.place(in: CGRect(x: 0, y: 0, width: CGFloat(rows), height: height))
    panel.layout()
    return (harness, panel)
}

@MainActor private func challengeID(_ harness: Harness) -> String? { harness.model.rows.first { $0.kind == .challenge }?.id }

@MainActor
@Suite("A challenge row's Return")
struct ChallengeArmTests {
    @Test("The first Return arms the row and accepts nothing, and the second accepts")
    func twoReturns() async throws {
        let (harness, panel) = await started()
        let id = try #require(challengeID(harness))
        panel.handle(.down)
        #expect(panel.focused == id)
        #expect(panel.handle(.open))
        #expect(panel.armed == id)
        #expect(panel.content.armed == id)
        #expect(harness.model.rows.contains { $0.id == id && $0.kind == .challenge })
        #expect(panel.rowView(.row(id))?.accessibilityHelp() == "Return accepts. Delete declines.")
        #expect(panel.handle(.open))
        await panel.pending?.value
        #expect(await eventually { !harness.model.rows.contains { $0.id == id && $0.kind == .challenge } })
        #expect(panel.armed == nil)
    }

    @Test("Delete on an armed row declines it")
    func deleteDeclines() async throws {
        let (harness, panel) = await started()
        let id = try #require(challengeID(harness))
        panel.handle(.down)
        panel.handle(.open)
        panel.handle(.remove)
        await panel.pending?.value
        #expect(await eventually { !harness.model.rows.contains { $0.id == id } })
        #expect(harness.transport.requests.contains { $0.contains("decline") })
        #expect(!harness.transport.requests.contains { $0.contains("accept") })
    }

    @Test("Any move of the selection disarms, and so does leaving the list")
    func moveDisarms() async throws {
        let (harness, panel) = await started()
        let id = try #require(challengeID(harness))
        panel.handle(.down)
        panel.handle(.open)
        panel.handle(.down)
        #expect(panel.armed == nil)
        #expect(panel.content.armed == nil)
        panel.handle(.up)
        #expect(panel.focused == id)
        panel.handle(.open)
        #expect(panel.armed == id)
        panel.handle(.escape)
        #expect(panel.armed == nil)
        #expect(harness.model.rows.contains { $0.id == id })
    }

    @Test("An armed row is one line taller, its words fit the row and its buttons move down with it")
    func geometry() async throws {
        let (harness, panel) = await started()
        let id = try #require(challengeID(harness))
        func height() -> CGFloat {
            panel.geometry.entries.first { if case .row(let item) = $0.part { item.id == id } else { false } }!.frame.height
        }
        let rest = height()
        panel.handle(.down)
        panel.handle(.open)
        #expect(height() == rest + RailMetrics.armedExtra)
        let buttons = RailGeometry.answerButtons(width: 200, armed: true)
        #expect(buttons.accept.minY == RailGeometry.answerButtons(width: 200).accept.minY + RailMetrics.armedExtra)
        #expect(RailWords.armed == "Return accepts. Delete declines.")
    }

    @Test("The pointer's Accept still accepts at once")
    func pointer() async throws {
        let (harness, panel) = await started()
        let id = try #require(challengeID(harness))
        panel.activate(.accept(id))
        await panel.pending?.value
        #expect(await eventually { !harness.model.rows.contains { $0.id == id && $0.kind == .challenge } })
    }
}

@MainActor
@Suite("A held seek")
struct WithdrawTests {
    private func seeking(_ harness: Harness, realTime: Bool) async -> String? {
        var form = NewGameForm()
        form.kind = realTime ? .realTime : .correspondence
        form.timeMode = realTime ? .realTime : .correspondence
        form.minutes = 10
        form.increment = 0
        guard await harness.model.startNewGame(form) == .started else { return nil }
        return harness.model.rows.first { $0.kind == .seek }?.id
    }

    @Test("A real-time seek offers Withdraw, Delete on its row withdraws it, and no request goes out")
    func realTime() async throws {
        let (harness, panel) = await started()
        let id = try #require(await seeking(harness, realTime: true))
        #expect(await eventually { panel.content.items.first { $0.id == id }?.canWithdraw == true })
        let sent = harness.transport.requests.count
        var guardCount = 0
        while panel.focused != id, guardCount < 40 {
            panel.handle(.down)
            guardCount += 1
        }
        #expect(panel.focused == id)
        #expect(panel.handle(.remove))
        #expect(!harness.model.rows.contains { $0.id == id })
        #expect(harness.model.seekTasks[id] == nil)
        #expect(harness.transport.requests.count == sent)
    }

    @Test("Withdraw is drawn as the answers are: a button in the row, hit by the pointer, with an accessibility action")
    func button() async throws {
        let (harness, panel) = await started(height: 1100)
        let id = try #require(await seeking(harness, realTime: true))
        #expect(await eventually { panel.content.items.first { $0.id == id }?.canWithdraw == true })
        let entry = try #require(panel.geometry.entries.first { if case .row(let item) = $0.part { item.id == id } else { false } })
        #expect(entry.frame.height == RailMetrics.rowHeight + RailMetrics.challengeExtra)
        let rect = RailGeometry.withdrawButton(width: entry.frame.width)
        let point = CGPoint(x: entry.frame.minX + rect.midX, y: entry.frame.minY + panel.geometry.clip.minY + rect.midY)
        #expect(panel.target(at: point) == .withdraw(id))
        let actions = panel.rowView(.row(id))?.accessibilityCustomActions() ?? []
        #expect(actions.map(\.name) == ["Withdraw"])
        panel.activate(.withdraw(id))
        #expect(!harness.model.rows.contains { $0.id == id })
    }

    @Test("A correspondence seek has no task to cancel, so it offers no Withdraw and Delete does nothing")
    func correspondence() async throws {
        let (harness, panel) = await started()
        let id = try #require(await seeking(harness, realTime: false))
        panel.refresh()
        #expect(panel.content.items.first { $0.id == id }?.canWithdraw == false)
        var guardCount = 0
        while panel.focused != id, guardCount < 40 {
            panel.handle(.down)
            guardCount += 1
        }
        #expect(!panel.handle(.remove))
        #expect(harness.model.rows.contains { $0.id == id })
    }
}

@MainActor
@Suite("All finished games")
struct FinishedTailTests {
    private func launched(archive: Bool = true) async -> (Harness, RailPanel) {
        let harness = Harness.make()
        harness.model.archive.store = archive ? MemoryArchiveStore() : nil
        await harness.model.start()
        await harness.model.archive.task?.value
        let panel = RailPanel(model: harness.model)
        panel.place(in: CGRect(x: 0, y: 0, width: 218, height: 924))
        panel.layout()
        return (harness, panel)
    }

    @Test("It is present because the archive holds more games than the sidebar shows")
    func present() async throws {
        let (harness, _) = await launched()
        let shown = harness.model.rows.filter { $0.group == .finished }.count
        #expect(shown < harness.model.archive.rows.count)
        #expect(RailBuilder.finishedTail(harness.model) != nil)
    }

    @Test("Without an archive the command cannot act, so the row is absent")
    func off() async throws {
        let (harness, panel) = await launched(archive: false)
        #expect(RailBuilder.finishedTail(harness.model) == nil)
        #expect(panel.content.tail == nil)
    }

    @Test("Watch keeps its own All games row, and the Games row is not shown there")
    func watchKeepsItsOwn() async throws {
        let (harness, _) = await launched()
        harness.model.railView = .watch
        #expect(RailBuilder.finishedTail(harness.model) == nil)
    }
}

@MainActor
@Suite("Help words")
struct HelpWordsTests {
    @Test("The plate says Settings with its key, and Moves its line with its key")
    func plateAndMoves() async {
        let (_, panel) = await started()
        #expect(panel.settingsButton.toolTip == "Settings, Cmd-comma")
        #expect(panel.settingsButton.accessibilityHelp() == "Settings, Cmd-comma")
        #expect(RailHelp.moves == "Hide or show Moves, Cmd-L")
    }

    @Test("Each button of the foot says what it does in plain words, naming the opponent where it asks one")
    func foot() {
        #expect(RecordFootHelp.words(for: .offerDraw, opponent: "Marit") == "Ask Marit for a draw")
        #expect(RecordFootHelp.words(for: .askTakeback, opponent: "Marit") == "Ask Marit for a takeback")
        #expect(RecordFootHelp.words(for: .offerDraw, opponent: nil) == "Ask your opponent for a draw")
        #expect(RecordFootHelp.words(for: .send, opponent: nil) == "Send the placed move, Return")
        let foot = RecordFootView(frame: .zero)
        foot.opponentName = "Marit"
        var plan = RecordFootPlan(mode: .play)
        plan.actions = [
            GameAction(kind: .offerDraw, title: "Offer a draw", isEnabled: true, hold: nil),
            GameAction(kind: .resign, title: "Resign", isEnabled: true, hold: 1),
        ]
        foot.apply(plan)
        #expect(foot.button(for: .offerDraw)?.toolTip == "Ask Marit for a draw")
        #expect(foot.button(for: .offerDraw)?.accessibilityHelp() == "Ask Marit for a draw")
        #expect(foot.button(for: .resign)?.toolTip == "Resign this game")
        #expect(foot.button(for: .resign)?.accessibilityHelp() == "Resign this game. Hold for one second.")
    }

    @Test("Every word written is plain")
    func plain() {
        let words = GameActionKind.allCases.map { RecordFootHelp.words(for: $0, opponent: "Marit") }
            + [RailHelp.settings, RailHelp.moves, RailWords.armed, RailWords.withdraw, RailWords.allFinished,
               RecordFootHelp.evaluate(running: true), RecordFootHelp.evaluate(running: false),
               RecordFootHelp.analyse(running: true), RecordFootHelp.analyse(running: false),
               RecordFootHelp.playPause, RecordFootHelp.copyGame]
        for text in words {
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}") && !text.contains("!"), "\(text)")
            #expect(!text.contains("\u{2192}") && !text.lowercased().contains("signals"), "\(text)")
        }
    }
}
