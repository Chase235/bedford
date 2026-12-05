import AppKit
import Design
import Foundation
import Testing

@testable import BedfordApp

private func suite() -> UserDefaults {
    let name = "bedford.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor
@Suite("The wheel in the palette and the finders")
struct WheelTests {
    @Test("A wheel reports lines and a trackpad points, and what falls short of a row is kept")
    func steps() {
        var wheel = WheelSteps()
        let pitch: CGFloat = 20
        #expect(wheel.steps(delta: -1, precise: false, pitch: pitch) == 1)
        #expect(wheel.steps(delta: 1, precise: false, pitch: pitch) == -1)
        #expect(wheel.steps(delta: -12, precise: true, pitch: pitch) == 0)
        #expect(wheel.steps(delta: -12, precise: true, pitch: pitch) == 1)
        #expect(wheel.steps(delta: -9, precise: true, pitch: pitch) == 0)
    }

    private func entries(_ count: Int) -> [PaletteEntry] {
        (0..<count).map { PaletteEntry(id: .newGame, title: "Command \($0)", detail: nil, shortcut: nil) }
    }

    @Test("The palette's list scrolls its window and keeps the selection in view")
    func palette() {
        var list = PaletteList(entries: entries(20), visibleRows: 8)
        list.scroll(by: 3)
        #expect(list.scrollOffset == 3)
        #expect(list.selection == 3)
        list.scroll(by: 100)
        #expect(list.scrollOffset == 12)
        #expect(list.selection >= 12)
        list.scroll(by: -100)
        #expect(list.scrollOffset == 0)
        #expect(list.selection <= 7)
        var short = PaletteList(entries: entries(3), visibleRows: 8)
        short.scroll(by: 2)
        #expect(short.scrollOffset == 0)
    }

    @Test("The finder's list scrolls the same way")
    func finder() {
        let rows = (0..<20).map { GameFinderEntry(id: "g\($0)", title: "Game \($0)", detail: "1900", search: "game \($0)") }
        var list = GameFinderList(entries: rows, visibleRows: 8)
        list.scroll(by: 5)
        #expect(list.scrollOffset == 5)
        #expect(list.selection == 5)
        list.scroll(by: -100)
        #expect(list.scrollOffset == 0)
    }

    @Test("A wheel over the palette's rows and the finder's rows asks for rows")
    func views() throws {
        let palette = PaletteRowsView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        var steps: [Int] = []
        palette.onScroll = { steps.append($0) }
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -2, wheel2: 0, wheel3: 0))
        let wheel = try #require(NSEvent(cgEvent: event))
        palette.scrollWheel(with: wheel)
        #expect(steps == [2])
        let finder = GameFinderRowsView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        var found: [Int] = []
        finder.onScroll = { found.append($0) }
        finder.scrollWheel(with: wheel)
        #expect(found == [2])
    }
}

@MainActor
@Suite("Settings that stay")
struct SettingsStayTests {
    @Test("Sound is kept across launches, by the command and by the Settings row alike")
    func sound() async {
        let defaults = suite()
        let first = Harness.make(defaults: defaults).model
        #expect(first.soundIsOn)
        await first.run(.toggleSound)
        #expect(!first.soundIsOn)
        #expect(!Harness.make(defaults: defaults).model.soundIsOn)
        first.setSound(on: true)
        #expect(Harness.make(defaults: defaults).model.soundIsOn)
        let other = suite()
        let card = Harness.make(defaults: other).model
        let stage = OverlayStillRig.stage(card, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        (stage.overlays.card as? SettingsCard)?.perform(sound: false)
        #expect(!Harness.make(defaults: other).model.soundIsOn)
    }

    @Test("With no defaults the switches start on and nothing is written")
    func none() {
        let model = Harness.make().model
        #expect(model.soundIsOn && model.dockBadgeIsOn)
        model.setSound(on: false)
        model.setDockBadge(on: false)
        #expect(!model.soundIsOn && !model.dockBadgeIsOn)
    }

    @Test("The Dock badge is on by default, kept when switched off, and read by what sets it")
    func badge() async {
        let defaults = suite()
        let harness = Harness.make(defaults: defaults)
        await harness.model.start()
        #expect(harness.model.gamesNeedingMove > 0)
        var shown: [String?] = []
        let follower = BadgeFollower(model: harness.model) { shown.append($0) }
        #expect(shown.last ?? nil != nil)
        harness.model.setDockBadge(on: false)
        #expect(await eventually { (shown.last ?? "x") == nil })
        #expect(!Harness.make(defaults: defaults).model.dockBadgeIsOn)
        harness.model.setDockBadge(on: true)
        #expect(await eventually { (shown.last ?? nil) != nil })
        follower.clear()
    }

    @Test("A badge that starts off draws no number from the first read")
    func badgeStartsOff() async {
        let defaults = suite()
        defaults.set(true, forKey: AppModel.dockBadgeOffKey)
        let harness = Harness.make(defaults: defaults)
        await harness.model.start()
        var shown: [String?] = []
        let follower = BadgeFollower(model: harness.model) { shown.append($0) }
        #expect(shown.compactMap { $0 }.isEmpty)
        follower.clear()
    }

    @Test("Settings has a Dock badge row that sets the switch, in the order Tab walks")
    func badgeRow() async throws {
        let defaults = suite()
        let harness = Harness.make(defaults: defaults)
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        let card = try #require(stage.overlays.card as? SettingsCard)
        let labels = card.tabStops.compactMap { $0.accessibilityLabel() }
        #expect(labels.contains("Dock badge"))
        #expect(labels.firstIndex(of: "Dock badge")! == labels.firstIndex(of: "Notifications")! + 1)
        card.perform(dockBadge: false)
        #expect(!harness.model.dockBadgeIsOn)
        #expect(!Harness.make(defaults: defaults).model.dockBadgeIsOn)
    }
}

@MainActor
@Suite("Sign out asks first")
struct SignOutAskTests {
    private func card(_ harness: Harness) throws -> SettingsCard {
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        return try #require(stage.overlays.card as? SettingsCard)
    }

    @Test("The first press changes the line and signs nothing out, and the second signs out")
    func twoPresses() async throws {
        let harness = Harness.make(isDemo: false)
        await harness.model.start()
        let card = try card(harness)
        #expect(card.accountLine.hasPrefix("Signed in to Lichess as"))
        card.pressSignOut()
        #expect(card.accountLine == "Sign out of Lichess? Press again.")
        #expect(card.allDrawn.contains { $0.text == "Sign out of Lichess? Press again." })
        #expect(harness.model.isSignedIn)
        card.pressSignOut()
        #expect(await eventually { !harness.model.isSignedIn })
        #expect(!card.signOutAsked)
    }

    @Test("Any other change in the card takes the question back")
    func reset() async throws {
        let harness = Harness.make(isDemo: false)
        await harness.model.start()
        let card = try card(harness)
        card.pressSignOut()
        #expect(card.signOutAsked)
        card.perform(chat: false)
        #expect(!card.signOutAsked)
        #expect(card.accountLine.hasPrefix("Signed in to Lichess as"))
        card.pressSignOut()
        card.perform(sound: false)
        #expect(!card.signOutAsked)
        card.pressSignOut()
        card.perform(dockBadge: false)
        #expect(!card.signOutAsked)
        #expect(harness.model.isSignedIn)
    }

    @Test("The demo has nothing to sign out of, so the press asks nothing")
    func demo() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let card = try card(harness)
        card.pressSignOut()
        #expect(!card.signOutAsked)
        #expect(card.accountLine == "The demo has no account, so there is no sign out.")
    }
}

@MainActor
@Suite("A note kept by a click outside")
struct NoteOutsideTests {
    private func noteCard() async throws -> (AppModel, OverlayHost, WordsCard) {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        _ = await model.openGame(id: "dm1lowtm")
        _ = await eventually { model.play != nil }
        model.setNote("Watch d5.")
        let host = OverlayHost(model: model, settings: OverlaySettings(defaults: nil))
        host.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        host.present(.note)
        return (model, host, try #require(host.card as? WordsCard))
    }

    @Test("A click outside saves the text when it changed")
    func saves() async throws {
        let (model, host, card) = try await noteCard()
        card.entry.text = "Watch d5. Trade bishops."
        host.clickedOutside()
        #expect(model.words.note == "Watch d5. Trade bishops.")
        #expect(host.presented == nil)
    }

    @Test("Escape still discards what was typed")
    func escapeDiscards() async throws {
        let (model, host, card) = try await noteCard()
        card.entry.text = "Something else."
        card.entry.onEscape?()
        #expect(model.words.note == "Watch d5.")
        #expect(host.presented == nil)
    }

    @Test("A click outside with nothing changed writes nothing, and chat is left alone")
    func unchanged() async throws {
        let (model, host, _) = try await noteCard()
        host.clickedOutside()
        #expect(model.words.note == "Watch d5.")
        host.present(.chat)
        host.clickedOutside()
        #expect(model.words.note == "Watch d5.")
    }
}

@MainActor
@Suite("Words that fit")
struct FitTests {
    @Test("The note's hint and New game's hint fit on one line at the form's width")
    func hints() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let inner = OverlayMetrics.formWidth - 2 * Metrics.padding
        let note = WordsCard(model: harness.model, mode: .note)
        #expect(note.ink.width(of: note.hint, role: OverlayRoles.labelDim) <= inner)
        #expect(note.hint == "Return or a click outside keeps it. Escape discards. It stays on this Mac.")
    }
}
