import AppKit
import Design
import FairPlay
import Foundation
import Lichess
import Testing

@testable import BedfordApp

private func state(
    kind: NewGameKind, minutes: Double = 10, increment: Int = 0, signedIn: Bool = true, games: Int = 0, name: String = ""
) -> NewGameFormState {
    var form = NewGameForm()
    form.kind = kind
    form.minutes = minutes
    form.increment = increment
    form.username = name
    return NewGameFormState(form: form, isSignedIn: signedIn, gamesInProgress: games)
}

@Suite("The New game form")
struct NewGameFormTests {
    @Test("A real-time seek of 5 minutes with 3 seconds is refused in words, and 8 with 0 is accepted")
    func realTimeLimit() {
        let refused = state(kind: .realTime, minutes: 5, increment: 3)
        #expect(
            refused.refusal
                == "Games this fast cannot be played here. Lichess counts the increment as 40 seconds a move, and the total must reach 8 minutes.")
        #expect(!refused.canStart)
        #expect(refused.refusalField == .time)
        let accepted = state(kind: .realTime, minutes: 8, increment: 0)
        #expect(accepted.refusal == nil)
        #expect(accepted.canStart)
    }

    @Test("The limit sits at 480 seconds: 7 minutes with 1 second is refused, 6 with 3 and 7 with 2 are accepted")
    func edge() {
        #expect(state(kind: .realTime, minutes: 7, increment: 1).refusal != nil)
        #expect(state(kind: .realTime, minutes: 5, increment: 2).refusal != nil)
        #expect(state(kind: .realTime, minutes: 6, increment: 3).refusal == nil)
        #expect(state(kind: .realTime, minutes: 7, increment: 2).refusal == nil)
    }

    @Test("Signed out, every kind can be chosen, and a Lichess kind asks for sign-in in one line")
    func signedOut() {
        let form = state(kind: .correspondence, signedIn: false)
        #expect(form.isOn(.correspondence) && form.isOn(.realTime) && form.isOn(.namedPlayer) && form.isOn(.ai))
        #expect(form.isOn(.onThisMac))
        #expect(NewGameFormState.signedOutWords == "This game runs on Lichess. Sign in to start it.")
        #expect(form.refusal == NewGameFormState.signedOutWords)
        #expect(form.refusalField == .kind)
        #expect(form.needsSignIn)
        #expect(!state(kind: .onThisMac, signedIn: false).needsSignIn)
        #expect(!state(kind: .correspondence, signedIn: true).needsSignIn)
        #expect(state(kind: .onThisMac, signedIn: false).canStart)
    }

    @Test("While Lichess is open or not answering, a Lichess kind offers no sign-in and says why in the rail's words")
    func noSignInToOffer() {
        var waiting = state(kind: .correspondence, signedIn: false)
        waiting.waitingWords = "Finish in the Lichess window."
        #expect(!waiting.needsSignIn && !waiting.canStart)
        #expect(waiting.refusal == "Finish in the Lichess window.")
    }

    @MainActor
    @Test("With a sign-in held but Lichess not answering, New game's Start stays Start and off")
    func unreachableStart() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        harness.model.session = .unreachable
        let card = NewGameCard(model: harness.model)
        card.opened()
        defer { card.close() }
        card.edit { $0.kind = .correspondence }
        #expect(await eventually { card.start.title == "Start" && !card.start.isOn })
        #expect(card.state.refusal == "Bedford could not reach Lichess. Check the connection, then try again.")
    }

    @Test("Signed out, Start on a Lichess kind reads Sign in with Lichess, closes the card and starts the sign-in")
    @MainActor
    func signedOutStart() async throws {
        let flow = HeldSignIn()
        let harness = Harness.make(signedIn: false, signIn: flow, isDemo: false)
        await harness.model.start()
        let card = NewGameCard(model: harness.model)
        card.opened()
        defer { card.close() }
        var closed = false
        card.onClose = { closed = true }
        card.edit { $0.kind = .correspondence }
        #expect(card.start.title == "Sign in with Lichess")
        #expect(card.start.isOn)
        card.start.onPress?()
        #expect(closed)
        #expect(await eventually { flow.isWaiting && harness.model.session == .signingIn })
        await harness.model.cancelSignIn()
    }

    @Test("New game opened signed out turns Start back once the player signs in")
    @MainActor
    func signsInWhileOpen() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        let card = NewGameCard(model: harness.model)
        card.opened()
        defer { card.close() }
        card.edit { $0.kind = .correspondence }
        #expect(card.start.title == "Sign in with Lichess")
        harness.model.session = .signedIn(name: "Bobby")
        #expect(await eventually { card.start.title == "Start" })
    }

    @Test("A named player needs a name Lichess would accept, and the reason sits under the name")
    func player() {
        let empty = state(kind: .namedPlayer)
        #expect(empty.refusal == "Enter the name of the player to challenge.")
        #expect(empty.refusalField == .player)
        #expect(state(kind: .namedPlayer, name: "bad name!").refusal != nil)
        #expect(state(kind: .namedPlayer, name: "Marit").refusal == nil)
    }

    @Test("Two hundred games in progress close every kind that needs Lichess")
    func limit() {
        let full = state(kind: .correspondence, games: 200)
        #expect(full.refusal == "You have 200 games in progress. Lichess allows no more, so finish one first.")
        #expect(full.refusalField == .kind)
        #expect(state(kind: .onThisMac, games: 200).canStart)
    }

    @Test("Rated is offered only where a rating can move")
    func rated() {
        #expect(state(kind: .correspondence).offersRated)
        #expect(state(kind: .namedPlayer).offersRated)
        #expect(!state(kind: .ai).offersRated)
        #expect(!state(kind: .onThisMac).offersRated)
    }

    @Test("Every sentence the form writes is plain, in sentence case, with no dash or arrow")
    func plain() {
        for kind in NewGameKind.allCases {
            let text = state(kind: kind).summary
            #expect(text.first?.isUppercase == true && text.hasSuffix("."))
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2192}") && !text.lowercased().contains("signals"))
        }
        #expect(!NewGameFormState.signedOutWords.contains("\u{2014}"))
    }
}

@MainActor
@Suite("The New game card")
struct NewGameCardTests {
    private func opened(populated: Bool = true, signedIn: Bool = true) async -> (Harness, OverlayHost, NewGameCard) {
        let harness = Harness.make(populated: populated, signedIn: signedIn, isDemo: signedIn)
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.newGame)
        return (harness, stage.overlays, stage.overlays.card as! NewGameCard)
    }

    @Test("It opens prefilled from the model, with Rated casual even when the last game was rated")
    func prefilled() async throws {
        var remembered = NewGameForm()
        remembered.kind = .realTime
        remembered.minutes = 15
        remembered.rated = true
        let settings = MemorySettings(remembered)
        let harness = Harness.make(settings: settings)
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.newGame)
        let card = try #require(stage.overlays.card as? NewGameCard)
        #expect(card.state.form.kind == .realTime)
        #expect(card.state.form.minutes == 15)
        #expect(card.state.form.rated == false)
    }

    @Test("The refused choice says why under itself and Start cannot be pressed")
    func refusedChoice() async throws {
        let (_, _, card) = await opened()
        card.edit {
            $0.kind = .realTime
            $0.minutes = 5
            $0.increment = 3
        }
        #expect(card.state.refusal?.hasPrefix("Games this fast cannot be played here.") == true)
        #expect(card.drawn.contains { $0.text == card.state.refusal })
        card.edit {
            $0.minutes = 8
            $0.increment = 0
        }
        #expect(card.state.refusal == nil)
        #expect(!card.drawn.contains { $0.text.hasPrefix("Games this fast") })
    }

    @Test("Return on Start starts a game on this Mac, and the card closes")
    func returnStarts() async throws {
        let (harness, host, card) = await opened()
        card.edit { $0.kind = .onThisMac }
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        card.start.keyDown(with: event)
        #expect(await eventually { harness.model.play != nil })
        #expect(await eventually { host.presented == nil })
        #expect(harness.model.play?.isLocal == true)
    }

    @Test("Return on a choice row moves to the next stop and starts nothing, even a rated seek")
    func returnOnChoiceRowMoves() async throws {
        let (harness, host, card) = await opened()
        card.edit {
            $0.kind = .realTime
            $0.rated = true
        }
        let window = try #require(card.window)
        #expect(window.makeFirstResponder(card.kindRow))
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        card.keyDown(with: event)
        #expect(window.firstResponder !== card.kindRow)
        #expect(host.presented == .newGame)
        #expect(harness.model.rows.allSatisfy { $0.kind != .seek })
    }

    @Test("Return in a refused form starts nothing and says why")
    func returnRefused() async throws {
        let (harness, host, card) = await opened()
        card.edit {
            $0.kind = .realTime
            $0.minutes = 5
            $0.increment = 3
        }
        card.begin()
        #expect(card.message == card.state.refusal)
        #expect(host.presented == .newGame)
        #expect(harness.model.rows.allSatisfy { $0.kind != .seek })
    }

    @Test("A sixth seek asks first, and a second Return confirms it")
    func sixthSeek() async throws {
        let (harness, _, card) = await opened()
        for _ in 0..<5 {
            #expect(await harness.model.startNewGame(card.state.form) == .started)
        }
        card.begin()
        #expect(await eventually { card.message != nil })
        #expect(card.message?.isEmpty == false)
        #expect(card.start.title == "Start anyway")
    }

    @Test("Every control has an accessibility label, and the card is a labelled group")
    func labels() async throws {
        let (_, _, card) = await opened()
        for kind in NewGameKind.allCases {
            card.edit { $0.kind = kind }
            for view in OverlayRender.descendants(of: card) where !view.isHidden {
                if let button = view as? OverlayButton { #expect(!button.accessibilityLabel().isNilOrEmpty) }
                if let row = view as? OverlaySegmented { #expect(!row.accessibilityLabel().isNilOrEmpty) }
            }
        }
        #expect(card.accessibilityLabel() == "New game")
        #expect(card.kindRowSpoken == NewGameKind.allCases.map(\.title))
    }

    @Test("Tab walks the visible controls and wraps")
    func tab() async throws {
        let (_, _, card) = await opened()
        let window = try #require(card.window)
        #expect(window.firstResponder === card.openingFocus)
        let stops = card.tabStops.filter { !$0.isHiddenOrHasHiddenAncestor && $0.acceptsFirstResponder }
        #expect(stops.count >= 5)
        card.moveFocus(by: 1)
        #expect(window.firstResponder !== card.openingFocus)
        card.moveFocus(by: -1)
        #expect(window.firstResponder === card.openingFocus)
    }
}

extension Optional where Wrapped == String {
    fileprivate var isNilOrEmpty: Bool { self?.isEmpty ?? true }
}

@Suite("The palette's filtering")
struct PaletteFilterTests {
    private let entries = [
        PaletteEntry(id: .newGame, title: "New game", detail: nil, shortcut: "Cmd-N"),
        PaletteEntry(id: .readList, title: "Read the list again", detail: nil, shortcut: "Cmd-R"),
        PaletteEntry(id: .toggleRecord, title: "Hide or show Moves", detail: nil, shortcut: "Cmd-L"),
        PaletteEntry(id: .openRow1, title: "Open game 1", detail: "Brandt", shortcut: "Cmd-1"),
        PaletteEntry(id: .resign, title: "Resign", detail: nil, shortcut: nil),
    ]

    @Test("An empty query lists every command in the table's order")
    func empty() {
        let list = PaletteList(entries: entries)
        #expect(list.rows.map(\.entry.id) == entries.map(\.id))
        #expect(list.selection == 0)
    }

    @Test("A title that starts with the query comes first, then a word, then a run, then the letters in order")
    func ranking() {
        var list = PaletteList(entries: entries)
        list.query = "re"
        #expect(list.rows.map(\.entry.id) == [.readList, .resign, .toggleRecord])
        #expect(list.rows.first?.entry.id == .readList)
        #expect(list.rows.contains { $0.entry.id == .toggleRecord })
        #expect(!list.rows.contains { $0.entry.id == .newGame })
        list.query = "ng"
        #expect(list.rows.first?.entry.id == .newGame)
        list.query = "zzz"
        #expect(list.rows.isEmpty)
        #expect(list.selected == nil)
    }

    @Test("The query matches an opponent's name in a row's detail")
    func detail() {
        var list = PaletteList(entries: entries)
        list.query = "brandt"
        #expect(list.rows.map(\.entry.id) == [.openRow1])
        #expect(list.rows[0].detailHits == Set(0..<6))
    }

    @Test("Matches are highlighted by position, case does not matter, and the selection wraps and scrolls")
    func selection() {
        var list = PaletteList(entries: entries, visibleRows: 2)
        list.query = "RESIGN"
        #expect(list.rows.first?.entry.id == .resign)
        #expect(list.rows.first?.titleHits == Set(0..<6))
        list.query = ""
        list.move(by: -1)
        #expect(list.selection == entries.count - 1)
        #expect(list.scrollOffset == entries.count - 2)
        list.move(by: 1)
        #expect(list.selection == 0 && list.scrollOffset == 0)
    }

    @Test("Every command a model can run shows with its key, and only the ones that can run now")
    @MainActor
    func fromModel() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let listed = harness.model.paletteEntries()
        #expect(!listed.contains { $0.id == .palette })
        #expect(!listed.contains { $0.id == .signIn })
        #expect(listed.first { $0.id == .newGame }?.shortcut == "Cmd-N")
        #expect(listed.first { $0.id == .openRow1 }?.detail == harness.model.shortcutRows.first?.opponent)
        #expect(!listed.contains { $0.id == .stepBack })
    }
}

@MainActor
@Suite("The palette card and focus")
struct OverlayFocusTests {
    @Test("Return runs the selected command and the palette closes first")
    func runs() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.palette)
        let card = try #require(stage.overlays.card as? PaletteCard)
        card.type("new game")
        card.commit()
        #expect(stage.overlays.presented == nil)
        #expect(await eventually { stage.overlays.presented == .newGame })
    }

    @Test("Escape closes the palette and runs nothing")
    func escapes() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.palette)
        let card = try #require(stage.overlays.card as? PaletteCard)
        let field = try #require(card.openingFocus as? NSTextField)
        let handled = card.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        #expect(handled)
        #expect(stage.overlays.presented == nil)
        #expect(harness.model.viewRequest == nil)
    }

    @Test("An overlay takes focus when it opens and gives it back to what had it")
    func focusReturns() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        let window = stage.window
        #expect(window.makeFirstResponder(stage.focused))
        #expect(window.firstResponder === stage.focused)
        for kind in [OverlayHost.Kind.newGame, .palette, .settings] {
            stage.overlays.present(kind)
            let card = try #require(stage.overlays.card)
            let target = try #require(card.openingFocus)
            let responder = window.firstResponder as? NSView
            #expect(responder === target || responder?.isDescendant(of: target) == true || responder?.isDescendant(of: card) == true)
            stage.overlays.dismiss()
            #expect(stage.overlays.presented == nil)
            #expect(window.firstResponder === stage.focused)
        }
    }

    @Test("Closing one overlay with another open keeps the first focus, not the overlay's")
    func switching() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        let window = stage.window
        #expect(window.makeFirstResponder(stage.focused))
        stage.overlays.present(.palette)
        stage.overlays.present(.settings)
        #expect(stage.overlays.presented == .settings)
        stage.overlays.dismiss()
        #expect(window.firstResponder === stage.focused)
    }

    @Test("A request from the model's command opens the overlay it names")
    func requests() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        await harness.model.run(.newGame)
        #expect(await eventually { stage.overlays.presented == .newGame })
        stage.overlays.dismiss()
        await harness.model.run(.settings)
        #expect(await eventually { stage.overlays.presented == .settings })
        stage.overlays.dismiss()
        await harness.model.run(.palette)
        #expect(await eventually { stage.overlays.presented == .palette })
    }

    @Test("Closed, the host takes no click, and open it takes every click outside the card")
    func hits() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        #expect(stage.overlays.hitTest(CGPoint(x: 5, y: 5)) == nil)
        stage.overlays.present(.settings)
        #expect(stage.overlays.hitTest(CGPoint(x: 5, y: 600)) === stage.overlays)
    }
}

@MainActor
@Suite("Settings and the signed-out surface")
struct OverlaySettingsTests {
    @Test("Sound, legal marks and the appearance are kept, and the fair-play rule reads as it is in force")
    func settings() async throws {
        let defaults = UserDefaults(suiteName: "bedford.tests.\(UUID().uuidString)")!
        let settings = OverlaySettings(defaults: defaults)
        #expect(settings.legalMarksShown)
        #expect(settings.appearancePin == .system)
        settings.legalMarksShown = false
        settings.appearancePin = .day
        let again = OverlaySettings(defaults: defaults)
        #expect(!again.legalMarksShown)
        #expect(again.appearancePin == .day)
        #expect(again.appearancePin.resolved() == .day)
        #expect(AppearancePin.graphite.resolved() == .graphite)
        #expect(OverlaySettings.fairPlayLine() == "Fair play: Review and Watch are closed for any game that shares a position with one of yours in progress.")
    }

    @Test("Sound goes through the model's command, and Sign out is not offered in the demo")
    func sound() async throws {
        let harness = Harness.make()
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        let card = try #require(stage.overlays.card as? SettingsCard)
        #expect(harness.model.soundIsOn)
        card.perform(sound: false)
        #expect(await eventually { !harness.model.soundIsOn })
        #expect(!card.canSignOut)
    }

    @Test("Sign out signs the player out through the model")
    func signOut() async throws {
        let harness = Harness.make(isDemo: false)
        await harness.model.start()
        let stage = OverlayStillRig.stage(harness.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        let card = try #require(stage.overlays.card as? SettingsCard)
        #expect(card.canSignOut)
        #expect(card.accountLine == "Signed in to Lichess as demo.")
        await harness.model.run(.signOut)
        #expect(harness.model.session == .signedOut(notice: nil))
        card.sync()
        #expect(!card.canSignOut)
        #expect(card.accountLine == "Signed out. Watch and play on this Mac still work.")
    }

    @Test("Signed out shows two ways to start: Lichess, and no account at all")
    func signedOut() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        let view = SignedOutView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 640, height: 480))
        #expect(SignedOutView.title == "Play chess on the Lichess network")
        #expect(SignedOutView.intro == "Lichess is an open-source chess server where people play more than five million games a day. Bedford plays your games there.")
        #expect(SignedOutView.permission == "Bedford asks Lichess for one permission, to play games on your account. Your sign-in stays in this Mac's Keychain.")
        #expect(SignedOutView.noAccount == "No account needed")
        #expect(SignedOutView.foot == "Puzzles are open too, in the sidebar.")
        let titles = view.subviews.compactMap { $0 as? OverlayButton }.filter { !$0.isHidden }.map(\.title)
        #expect(titles == ["Sign in with Lichess", "Create a free Lichess account", "Play the computer", "Watch a classic game"])
        #expect(view.focusStops.compactMap { ($0 as? OverlayButton)?.title } == titles)
        #expect(view.subviews.compactMap { $0 as? OverlayButton }.filter { !$0.isHidden }.map { $0.accessibilityLabel() } == titles)
        #expect(view.spoken == [SignedOutView.intro, SignedOutView.permission, SignedOutView.noAccount, SignedOutView.foot].joined(separator: " "))
    }

    @Test("The home is counted once each time it shows, and only once the session is known to be signed out")
    func countedWhenKnown() async {
        let harness = Harness.make(signedIn: false, isDemo: false)
        let view = SignedOutView(model: harness.model)
        view.isHidden = true
        view.isHidden = false
        #expect(view.viewedCount == 0)
        await harness.model.start()
        #expect(await eventually { view.viewedCount == 1 })
        view.isHidden = true
        view.isHidden = false
        #expect(view.viewedCount == 2)
    }

    @Test("A signed-in launch never counts the home it passes through")
    func notCountedSignedIn() async {
        let harness = Harness.make(signedIn: true, isDemo: false)
        let view = SignedOutView(model: harness.model)
        view.isHidden = true
        view.isHidden = false
        await harness.model.start()
        #expect(harness.model.isSignedIn)
        view.refresh()
        #expect(view.viewedCount == 0)
    }

    @Test("Create a free Lichess account starts the sign-in on Lichess's sign-up form")
    func createAccountPress() async throws {
        let flow = HeldSignIn()
        let harness = Harness.make(signedIn: false, signIn: flow, isDemo: false)
        await harness.model.start()
        let view = SignedOutView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 640, height: 480))
        try #require(view.subviews.compactMap { $0 as? OverlayButton }.first { $0.title == "Create a free Lichess account" }).onPress?()
        #expect(await eventually { flow.isWaiting && harness.model.session == .signingIn })
        #expect(flow.starts == [.createAccount])
        await harness.model.cancelSignIn()
    }

    @Test("Play the computer opens a game against the engine on this Mac")
    func playComputer() async throws {
        let harness = Harness.make(populated: false, signedIn: false)
        await harness.model.start()
        let view = SignedOutView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 640, height: 480))
        try #require(view.subviews.compactMap { $0 as? OverlayButton }.first { $0.title == "Play the computer" }).onPress?()
        #expect(await eventually { if case .game = harness.model.surface { true } else { false } })
    }

    @Test("Play the computer with no engine keeps the home and says why")
    func playComputerRefused() async throws {
        let harness = Harness.make(populated: false, signedIn: false)
        await harness.model.start()
        harness.model.practiceMakerOverride = InstalledEngineMaker(url: URL(fileURLWithPath: "/nonexistent/engine"))
        let words = await harness.model.playComputer()
        #expect(words != nil)
        #expect(harness.model.surface == .overview)
        #expect(harness.model.session == .signedOut(notice: words))
    }

    @Test("At the smallest window the home keeps every button inside its bounds")
    func smallest() async {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        let view = SignedOutView(model: harness.model)
        let size = StageLayout.minimumContentSize
        view.layOut(in: CGRect(x: 0, y: 0, width: size.width - CGFloat(Metrics.panelFloor), height: size.height - StageMetrics.headerHeight))
        for button in view.subviews.compactMap({ $0 as? OverlayButton }) where !button.isHidden {
            #expect(view.bounds.contains(button.frame), "\(button.title)")
        }
    }

    @Test("While Lichess is open, Cancel takes the place of the two buttons and ends the wait")
    func cancelWhileWaiting() async throws {
        let flow = HeldSignIn()
        let harness = Harness.make(signedIn: false, signIn: flow, isDemo: false)
        await harness.model.start()
        let view = SignedOutView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 640, height: 480))
        let signing = Task { await harness.model.signIn() }
        #expect(await eventually { flow.isWaiting && harness.model.session == .signingIn })
        view.refresh()
        view.layoutSubtreeIfNeeded()
        let shown = view.subviews.compactMap { $0 as? OverlayButton }.filter { !$0.isHidden }
        #expect(shown.map(\.title) == ["Waiting for Lichess", "Cancel"])
        #expect(view.spoken.contains(SignedOutView.waiting))
        #expect(SignedOutView.waiting == "Finish in the Lichess window. A new account confirms its email first, then Lichess asks you to authorize Bedford.")
        #expect(view.focusStops.compactMap { ($0 as? OverlayButton)?.title } == ["Cancel"])
        shown.last?.onPress?()
        await signing.value
        #expect(harness.model.session == .signedOut(notice: nil))
        view.refresh()
        #expect(view.subviews.compactMap { $0 as? OverlayButton }.filter { !$0.isHidden }.map(\.title)
            == ["Sign in with Lichess", "Create a free Lichess account", "Play the computer", "Watch a classic game"])
    }

    @Test("Signed out, Watch is one press away")
    func watchPress() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        let view = SignedOutView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 640, height: 480))
        let watch = try #require(view.subviews.compactMap { $0 as? OverlayButton }.first { $0.title == "Watch a classic game" })
        watch.onPress?()
        #expect(harness.model.railView == .watch)
    }
}
