import AppKit
import Testing

@testable import BedfordApp

@MainActor
@Suite("The menu bar")
struct MenuBarTests {
    private final class Heard {
        var opened: [String] = []
        var shows = 0
    }

    private func made(signedIn: Bool = true, populated: Bool = true, defaults: UserDefaults? = nil) async -> (Harness, MenuBarItem, Heard) {
        let harness = Harness.make(populated: populated, signedIn: signedIn, defaults: defaults)
        await harness.model.start()
        if populated, signedIn { _ = await eventually { harness.model.rows.contains { $0.group == .challenges } } }
        let heard = Heard()
        let bar = MenuBarItem(model: harness.model, open: { heard.opened.append($0) }, show: { heard.shows += 1 })
        bar.menuNeedsUpdate(bar.menu)
        return (harness, bar, heard)
    }

    @Test("The menu lists the games waiting for your move, with the time left, and a click opens one")
    func games() async throws {
        let (harness, bar, heard) = await made()
        let waiting = harness.model.rows.filter(\.needsMove)
        let titles = bar.menu.items.map(\.title)
        #expect(!waiting.isEmpty && waiting.allSatisfy { titles.contains($0.opponent) })
        #expect(!titles.contains("Lindqvist"), "a game on the opponent's move is listed")
        let first = try #require(bar.menu.items.first { $0.title == waiting[0].opponent })
        #expect(first.badge?.stringValue == waiting[0].timeLeft(at: harness.model.clock.now()))
        (first as? ActionMenuItem)?.run()
        #expect(heard.opened == [waiting[0].id])
    }

    @Test("A challenge can be accepted or declined without opening the window")
    func challenge() async throws {
        let (harness, bar, heard) = await made()
        let row = try #require(harness.model.rows.first { $0.canAnswer })
        let item = try #require(bar.menu.items.first { $0.title == row.opponent && $0.submenu != nil })
        #expect(item.submenu?.items.map(\.title) == ["Accept", "Decline"])
        (item.submenu?.items.last as? ActionMenuItem)?.run()
        #expect(await eventually { !harness.model.rows.contains { $0.id == row.id } })
        #expect(heard.opened.isEmpty && heard.shows == 0)
    }

    @Test("With nothing waiting, or signed out, the menu says so and still opens Bedford")
    func quiet() async {
        let (_, empty, _) = await made(populated: false)
        #expect(empty.menu.items.contains { $0.title == "No games waiting for your move" && !$0.isEnabled })
        let (_, out, heard) = await made(signedIn: false)
        #expect(out.menu.items.contains { $0.title == "Sign in to see your games" })
        (out.menu.items.first { $0.title == "Open Bedford" } as? ActionMenuItem)?.run()
        #expect(heard.shows == 1)
    }

    @Test("The icon is off until Settings turns it on, and the choice outlives a launch")
    func setting() async throws {
        let name = "menu-bar-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let harness = Harness.make(defaults: defaults)
        #expect(!harness.model.menuBarIsOn)
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        let card = try #require(stage.overlays.card as? SettingsCard)
        let labels = card.tabStops.compactMap { $0.accessibilityLabel() }
        #expect(labels.firstIndex(of: "Menu bar icon") == labels.firstIndex(of: "Dock badge").map { $0 + 1 })
        card.perform(menuBar: true)
        #expect(harness.model.menuBarIsOn && Harness.make(defaults: defaults).model.menuBarIsOn)
    }

    @Test("The count beside the icon is the games waiting, and nothing when there are none")
    func count() {
        #expect(MenuBarItem.count(0) == "" && MenuBarItem.count(3) == " 3")
        #expect(MenuBarItem.icon.isTemplate && MenuBarItem.icon.size.height == 18)
    }
}

@MainActor
@Suite("Settings in a short window")
struct SettingsFitTests {
    @Test("Every control of Settings can be scrolled into view and the card stays inside the window, down to the smallest one")
    func fits() throws {
        for size in [CGSize(width: 1512, height: 944), CGSize(width: 1080, height: 720), StageLayout.minimumContentSize] {
            let harness = Harness.make()
            let card = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
            card.place(in: size)
            #expect(CGRect(origin: .zero, size: size).contains(card.frame), "\(size) \(card.frame)")
            for stop in card.tabStops {
                card.reveal(stop)
                let seen = stop === card.doneButton ? card.bounds : card.visibleBody
                #expect(seen.insetBy(dx: -1, dy: -1).contains(stop.frame), "\(size) \(stop.accessibilityLabel() ?? "")")
            }
        }
    }
}
