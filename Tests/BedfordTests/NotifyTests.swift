import AppKit
import Foundation
import Lichess
import Testing

@testable import BedfordApp

private func game(_ id: String, _ opponent: String, mine: Bool, last: String? = nil) -> NotifyGame {
    NotifyGame(id: id, opponent: opponent, isMyTurn: mine, lastMove: last)
}

@Suite("The notification planner")
struct NotifyPlannerTests {
    private let waiting = [game("g1", "Marit", mine: false, last: "e2e4"), game("g2", "Brandt", mine: true, last: "d7d5")]

    /// A planner that has had its first read.
    private func primed() -> NotifyPlanner {
        var planner = NotifyPlanner()
        _ = planner.read(before: [], after: waiting, isActive: false)
        return planner
    }

    @Test("The first read after launch announces nothing, even with games waiting")
    func firstRead() {
        var planner = NotifyPlanner()
        #expect(planner.read(before: [], after: waiting, isActive: false).post.isEmpty)
    }

    @Test("A game that turns to the player's move is announced once, in plain words")
    func yourMove() {
        var planner = primed()
        let after = [game("g1", "Marit", mine: true, last: "e7e5"), waiting[1]]
        let plan = planner.read(before: waiting, after: after, isActive: false)
        #expect(plan.post.map(\.text) == ["Your move against Marit"])
        #expect(plan.post.first?.id == "move.g1")
        #expect(plan.post.first?.target == "g1")
        #expect(planner.read(before: after, after: after, isActive: false).post.isEmpty)
    }

    @Test("Nothing is announced while the player is looking, and it is not announced late")
    func active() {
        var planner = primed()
        let after = [game("g1", "Marit", mine: true, last: "e7e5"), waiting[1]]
        #expect(planner.read(before: waiting, after: after, isActive: true).post.isEmpty)
        #expect(planner.read(before: after, after: after, isActive: false).post.isEmpty)
    }

    @Test("A new move in a game that still waits on the player is announced, and a new game too")
    func newMoveAndNewGame() {
        var planner = primed()
        let after = [waiting[0], game("g2", "Brandt", mine: true, last: "g8f6"), game("g3", "Okafor", mine: true)]
        let plan = planner.read(before: waiting, after: after, isActive: false)
        #expect(plan.post.map(\.text) == ["Your move against Brandt", "Your move against Okafor"])
    }

    @Test("A move the player answered, or a game that left the list, withdraws its notice")
    func withdraws() {
        var planner = primed()
        let after = [waiting[0], game("g2", "Brandt", mine: false, last: "e2e4")]
        #expect(planner.read(before: waiting, after: after, isActive: false).withdraw == ["move.g2"])
        #expect(planner.read(before: waiting, after: [waiting[0]], isActive: false).withdraw == ["move.g2"])
    }

    @Test("A challenge is announced once with its terms, and withdrawn when it goes")
    func challenge() {
        var planner = primed()
        let event = NotifyEvent.challenged(id: "c1", by: "Marit", terms: "3 days per move")
        #expect(planner.event(event, before: waiting, isActive: false).post.map(\.text) == ["Marit challenges you: 3 days per move"])
        #expect(planner.event(event, before: waiting, isActive: false).post.isEmpty)
        #expect(planner.event(.challengeGone(id: "c1"), before: waiting, isActive: false).withdraw == ["challenge.c1"])
    }

    @Test("A challenge that arrived while the player was looking is never announced later")
    func challengeSeen() {
        var planner = primed()
        let event = NotifyEvent.challenged(id: "c1", by: "Marit", terms: "10+5")
        #expect(planner.event(event, before: waiting, isActive: true).post.isEmpty)
        #expect(planner.event(event, before: waiting, isActive: false).post.isEmpty)
    }

    @Test("A result says who won and how, once, and withdraws the move notice")
    func results() {
        var planner = primed()
        let won = NotifyEvent.finished(id: "g2", opponent: "Brandt", outcome: .won, status: "mate")
        let plan = planner.event(won, before: waiting, isActive: false)
        #expect(plan.post.map(\.text) == ["You won against Brandt by mate"])
        #expect(plan.withdraw == ["move.g2"])
        #expect(planner.event(won, before: waiting, isActive: false).post.isEmpty)
        #expect(NotifyPlanner.result(.lost, against: "Marit", status: "resign") == "You lost to Marit by resignation")
        #expect(NotifyPlanner.result(.won, against: "Marit", status: "outoftime") == "You won against Marit on time")
        #expect(NotifyPlanner.result(.drawn, against: "Marit", status: "draw") == "Draw against Marit")
        #expect(NotifyPlanner.result(.drawn, against: "Marit", status: "stalemate") == "Draw against Marit by stalemate")
        #expect(NotifyPlanner.result(.aborted, against: "Marit", status: "aborted") == "The game against Marit was aborted")
    }

    @Test("A result with no name in the event takes the opponent from the list")
    func resultName() {
        var planner = primed()
        let lost = NotifyEvent.finished(id: "g1", opponent: nil, outcome: .lost, status: "resign")
        #expect(planner.event(lost, before: waiting, isActive: false).post.map(\.text) == ["You lost to Marit by resignation"])
    }

    @Test("The stream's replay of a game already waiting is not news, and a new game on the player's move is")
    func started() {
        var planner = primed()
        #expect(planner.event(.started(waiting[1]), before: waiting, isActive: false).post.isEmpty)
        #expect(planner.event(.started(game("g1", "Marit", mine: false)), before: waiting, isActive: false).post.isEmpty)
        let fresh = planner.event(.started(game("g9", "Oriel", mine: true)), before: waiting, isActive: false)
        #expect(fresh.post.map(\.text) == ["Your move against Oriel"])
    }

    @Test("Events before the first read announce nothing, and after a reset the next read is a first read again")
    func beforeFirstRead() {
        var planner = NotifyPlanner()
        #expect(planner.event(.challenged(id: "c1", by: "Marit", terms: "10+5"), before: [], isActive: false).post.isEmpty)
        #expect(planner.event(.started(game("g9", "Oriel", mine: true)), before: [], isActive: false).post.isEmpty)
        planner = primed()
        planner.reset()
        let after = [game("g1", "Marit", mine: true, last: "e7e5"), waiting[1]]
        #expect(planner.read(before: waiting, after: after, isActive: false).post.isEmpty)
    }

    @Test("The badge is the number of games that need a move, and nothing at zero")
    func badge() {
        #expect(BadgePlan.label(needingMove: 0) == nil)
        #expect(BadgePlan.label(needingMove: 3) == "3")
        #expect(BadgePlan.label(needingMove: 12) == "12")
    }
}

@MainActor
final class RecordingNotifier: Notifier {
    var asked = 0
    var allows = true
    var posted: [Announcement] = []
    var withdrawn: [String] = []

    func requestPermission() async -> Bool {
        asked += 1
        return allows
    }

    func post(_ announcement: Announcement) { posted.append(announcement) }
    func withdraw(_ ids: [String]) { withdrawn += ids }
}

@MainActor
@Suite("Notifications in the model")
struct NotifyModelTests {
    /// A signed-in model that is not the demo, with a recording notifier and the setting on.
    private func rig(watched: Bool = false, on: Bool = true) async -> (Harness, RecordingNotifier) {
        let harness = Harness.make(isDemo: false)
        let notifier = RecordingNotifier()
        harness.model.installNotifier(notifier, isWatched: { watched })
        if on { await harness.model.setNotifications(true) }
        await harness.model.start()
        _ = await eventually { harness.model.rows.contains { $0.kind == .challenge } }
        harness.clock.advance(by: AppModel.launchQuiet + .seconds(1))
        await settle()
        return (harness, notifier)
    }

    /// The player answers Marit, and Marit replies a second later on the demo's clock.
    private func maritMoves(_ harness: Harness) async {
        _ = await harness.transport.world.move(id: "dm1lowtm", uci: "f1e2")
        await harness.model.readListAndWait(.timer)
        harness.clock.advance(by: .seconds(1))
        await settle()
        await harness.model.readListAndWait(.timer)
    }

    @Test("Launch posts nothing: not the games that wait, and not the challenge the stream replays")
    func launchIsQuiet() async {
        let (harness, notifier) = await rig()
        #expect(harness.model.gamesNeedingMove > 0)
        #expect(notifier.posted.isEmpty)
    }

    @Test("A reply found by a read is posted once, and a second read posts nothing more")
    func replyIsPosted() async {
        let (harness, notifier) = await rig()
        await maritMoves(harness)
        #expect(notifier.posted.map(\.text) == ["Your move against Marit"])
        #expect(notifier.posted.first?.target == "dm1lowtm")
        #expect(notifier.withdrawn.contains("move.dm1lowtm"))
        await harness.model.readListAndWait(.timer)
        #expect(notifier.posted.count == 1)
    }

    @Test("Nothing is posted while the app is in front with its window showing")
    func nothingWhileActive() async {
        let (harness, notifier) = await rig(watched: true)
        await maritMoves(harness)
        _ = await harness.transport.world.resign(id: "dm4lindq")
        await settle()
        #expect(notifier.posted.isEmpty)
    }

    @Test("Off posts nothing")
    func offPostsNothing() async {
        let (harness, notifier) = await rig(on: false)
        await maritMoves(harness)
        #expect(notifier.posted.isEmpty)
        #expect(notifier.asked == 0)
    }

    @Test("A game that ends is posted with the opponent and the result")
    func resultIsPosted() async {
        let (harness, notifier) = await rig()
        _ = await harness.transport.world.resign(id: "dm4lindq")
        #expect(await eventually { !notifier.posted.isEmpty })
        #expect(notifier.posted.map(\.text) == ["You lost to Lindqvist by resignation"])
    }

    @Test("A challenge that arrives after launch is posted with its terms, and one from the player is not")
    func challengeIsPosted() async throws {
        let (harness, notifier) = await rig()
        func challenge(_ id: String, from name: String, direction: String) throws -> LichessEvent {
            try json(LichessEvent.self, """
            {"type":"challenge","challenge":{"id":"\(id)","url":"https://lichess.org/\(id)","status":"created",
            "challenger":{"name":"\(name)","id":"\(name.lowercased())","rating":1842},
            "destUser":{"name":"demo","id":"demo","rating":1700},
            "variant":{"key":"standard","name":"Standard","short":"Std"},"rated":true,"speed":"correspondence",
            "timeControl":{"type":"correspondence","daysPerTurn":3},"color":"random",
            "perf":{"icon":"","name":"Correspondence"},"direction":"\(direction)"},"compat":{"bot":false,"board":true}}
            """)
        }
        await harness.model.handle(try challenge("ch000002", from: "Marit", direction: "in"))
        await harness.model.handle(try challenge("ch000002", from: "Marit", direction: "in"))
        await harness.model.handle(try challenge("ch000003", from: "demo", direction: "out"))
        #expect(notifier.posted.map(\.text) == ["Marit challenges you: 3 days per move"])
        #expect(notifier.posted.first?.id == "challenge.ch000002")
    }

    @Test("On asks the system once each time it is chosen, and a refusal leaves the setting off and says why")
    func permission() async {
        let harness = Harness.make(isDemo: false)
        let notifier = RecordingNotifier()
        harness.model.installNotifier(notifier, isWatched: { false })
        #expect(!harness.model.notificationsOn)
        #expect(notifier.asked == 0)
        notifier.allows = false
        await harness.model.setNotifications(true)
        #expect(notifier.asked == 1)
        #expect(!harness.model.notificationsOn)
        #expect(harness.model.notice == "Notifications are off for Bedford in System Settings.")
        notifier.allows = true
        await harness.model.setNotifications(true)
        #expect(harness.model.notificationsOn)
        await harness.model.setNotifications(false)
        #expect(!harness.model.notificationsOn)
        #expect(notifier.asked == 2)
    }

    @Test("The setting is kept across launches")
    func kept() async throws {
        let name = "bedford.notify.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = Harness.make(isDemo: false, defaults: defaults)
        first.model.installNotifier(RecordingNotifier(), isWatched: { false })
        await first.model.setNotifications(true)
        let second = Harness.make(isDemo: false, defaults: defaults)
        second.model.installNotifier(RecordingNotifier(), isWatched: { false })
        #expect(second.model.notificationsOn)
    }

    @Test("The demo never asks and never posts, and its row still turns on and off")
    func demoNeverAsks() async {
        let harness = Harness.make()
        let notifier = RecordingNotifier()
        harness.model.installNotifier(notifier, isWatched: { false })
        await harness.model.setNotifications(true)
        await harness.model.start()
        #expect(harness.model.notificationsOn)
        await maritMoves(harness)
        _ = await harness.transport.world.resign(id: "dm4lindq")
        await settle()
        #expect(notifier.asked == 0)
        #expect(notifier.posted.isEmpty)
        #expect(notifier.withdrawn.isEmpty)
        await harness.model.setNotifications(false)
        #expect(!harness.model.notificationsOn)
    }

    @Test("A clicked move notice opens that game, and a clicked result opens nothing")
    func click() async {
        let (harness, _) = await rig()
        await harness.model.openAnnounced("dm1lowtm")
        #expect(harness.model.surface == .game("dm1lowtm"))
        await harness.model.openOverview()
        await harness.model.openAnnounced("df01legl")
        #expect(harness.model.surface == .overview)
        #expect(harness.model.replay == nil)
    }

    @Test("The count for the badge follows the list")
    func badgeCount() async {
        let (harness, _) = await rig()
        let model = harness.model
        let start = model.gamesNeedingMove
        #expect(BadgePlan.label(needingMove: start) == String(start))
        _ = await harness.transport.world.move(id: "dm1lowtm", uci: "f1e2")
        await model.readListAndWait(.timer)
        #expect(model.gamesNeedingMove == start - 1)
        let empty = Harness.make(populated: false)
        await empty.model.start()
        #expect(BadgePlan.label(needingMove: empty.model.gamesNeedingMove) == nil)
    }
}

@MainActor
@Suite("The list read cadence, visible and hidden")
struct NotifyCadenceTests {
    @Test("Hidden with notifications off, nothing is read")
    func hiddenOff() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        model.setWindowVisible(true)
        model.setWindowVisible(false)
        #expect(!model.isListTimerRunning)
        #expect(model.listReadRate == nil)
    }

    @Test("Hidden with notifications on, the one timer reads every ten minutes with a minute of tolerance")
    func hiddenOn() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        await model.setNotifications(true)
        #expect(model.isListTimerRunning)
        #expect(model.listReadRate == ReadRate(every: .seconds(600), tolerance: .seconds(60)))
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(600)) })
        let first = harness.reads()
        harness.clock.advance(by: .seconds(599))
        await settle()
        #expect(harness.reads() == first)
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { harness.reads() == first + 1 })
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(600)) })
    }

    @Test("Showing the window goes back to five minutes, hiding goes to ten, and there is never a second timer")
    func switches() async {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        await model.setNotifications(true)
        model.setWindowVisible(true)
        #expect(model.listReadRate == ReadRate(every: .seconds(300), tolerance: .zero))
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(300)) })
        #expect(await eventually { !harness.clock.pendingDeadlines.contains(.seconds(600)) })
        model.setWindowVisible(false)
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(600)) })
        #expect(await eventually { !harness.clock.pendingDeadlines.contains(.seconds(300)) })
        await model.setNotifications(false)
        #expect(!model.isListTimerRunning)
        #expect(await eventually { !harness.clock.pendingDeadlines.contains(.seconds(600)) })
    }

    @Test("The hidden read asks the clock for one minute of tolerance, and the visible read for none")
    func tolerance() async {
        let asked = Journal()
        let clock = AppClock(
            now: { .now }, sleep: { _ in asked.add("exact"); try await Task.sleep(for: .seconds(3600)) },
            sleepLoosely: { every, tolerance in
                asked.add("\(every.components.seconds) within \(tolerance.components.seconds)")
                try await Task.sleep(for: .seconds(3600))
            })
        let model = AppModel.makeDemo(clock: clock, settings: MemorySettings(), library: { stubLibrary() }, populated: false).model
        await model.start()
        await model.setNotifications(true)
        #expect(await eventually { asked.entries.contains("600 within 60") })
        #expect(!asked.entries.contains { $0.hasPrefix("300") })
        let before = asked.entries.count
        model.setWindowVisible(true)
        #expect(await eventually { asked.entries.dropFirst(before).contains("exact") })
        #expect(asked.entries.filter { $0.contains("within") }.count == 1)
        await model.setNotifications(false)
        model.setWindowVisible(false)
    }

    @Test("Signed out, nothing is read however the setting stands")
    func signedOut() async {
        let harness = Harness.make(signedIn: false)
        await harness.model.start()
        await harness.model.setNotifications(true)
        #expect(!harness.model.isListTimerRunning)
    }
}

@MainActor
private final class Labels {
    var all: [String?] = []
}

@MainActor
@Suite("The Dock badge, the Settings row and the app's presence")
struct NotifyPresenceTests {
    @Test("The badge follows the list in the demo, and clears at zero and at quit")
    func badgeFollows() async {
        let harness = Harness.make()
        let model = harness.model
        let labels = Labels()
        let follower = BadgeFollower(model: model) { labels.all.append($0) }
        #expect(labels.all.isEmpty)
        await model.start()
        let count = model.gamesNeedingMove
        #expect(count > 0)
        #expect(await eventually { labels.all.last == .some(String(count)) })
        _ = await harness.transport.world.move(id: "dm1lowtm", uci: "f1e2")
        await model.readListAndWait(.timer)
        #expect(await eventually { labels.all.last == .some(String(count - 1)) })
        follower.clear()
        #expect(labels.all.last == .some(nil))
    }

    @Test("With no game that needs a move the badge is never set")
    func badgeAtZero() async {
        let harness = Harness.make(populated: false)
        let labels = Labels()
        let follower = BadgeFollower(model: harness.model) { labels.all.append($0) }
        await harness.model.start()
        await settle()
        #expect(labels.all.isEmpty)
        follower.clear()
    }

    @Test("Settings holds one Notifications row, reached by Tab, and choosing On turns the setting on")
    func settingsRow() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        let card = try #require(stage.overlays.card as? SettingsCard)
        let rows = card.tabStops.compactMap { $0 as? OverlaySegmented }.filter { $0.label == "Notifications" }
        let row = try #require(rows.first)
        #expect(rows.count == 1)
        #expect(row.accessibilityLabel() == "Notifications")
        #expect(row.segments.map(\.title) == ["On", "Off"])
        #expect(row.selected == 1)
        row.choose(0)
        #expect(await eventually { harness.model.notificationsOn })
        card.sync()
        #expect(row.selected == 0)
        row.choose(1)
        #expect(await eventually { !harness.model.notificationsOn })
    }

    @Test("With no bundle identifier there is no system notifier, so the bare executable never reaches the center")
    func noBundle() {
        #expect(SystemNotifier.make(bundleIdentifier: nil) == nil)
    }

    @Test("Closing the window does not quit")
    func staysRunning() {
        let delegate = AppDelegate(model: Harness.make().model)
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    @Test("The settings-notify state is one the snapshot mode knows")
    func snapshotState() {
        #expect(Snapshot.states.contains("settings-notify"))
    }
}
