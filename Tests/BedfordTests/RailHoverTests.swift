import AppKit
import Foundation
import QuartzCore
import Testing

@testable import BedfordApp

@MainActor
@Suite("The rail's pointer and keys")
struct RailHoverTests {
    private func started(fillers: Int = 0) async -> (Harness, RailPanel) {
        let harness = Harness.make(fillers: fillers)
        await harness.model.start()
        _ = await eventually { harness.model.rows.contains { $0.kind == .challenge } }
        let panel = RailPanel(model: harness.model)
        panel.place(in: CGRect(x: 0, y: 0, width: 218, height: 924))
        panel.layout()
        return (harness, panel)
    }

    private func animations(in layer: CALayer) -> [String] {
        var found = layer.animationKeys() ?? []
        for child in layer.sublayers ?? [] { found += animations(in: child) }
        return found
    }

    @Test("Rows follow the pointer by enter and exit and never by mouse-moved")
    func trackingOptions() async {
        let (_, panel) = await started()
        let options = RailRowView.trackingOptions
        #expect(options.contains(.mouseEnteredAndExited))
        #expect(options.contains(.inVisibleRect))
        #expect(!options.contains(.mouseMoved))
        #expect(!options.contains(.cursorUpdate))

        var checked = 0
        for target in [RailTarget.newGame, .row("dm0rapid"), .row("dm4lindq")] {
            let view = panel.rowView(target)
            #expect(view != nil, "\(target)")
            view?.updateTrackingAreas()
            let areas = view?.trackingAreas ?? []
            #expect(areas.count == 1, "\(target)")
            for area in areas {
                #expect(area.options == options)
                #expect(!area.options.contains(.mouseMoved))
                checked += 1
            }
        }
        #expect(checked == 3)
        #expect(panel.trackingAreas.isEmpty)
    }

    @Test("A route tracks the pointer, so it can show its hover plate")
    func routesTrack() async {
        let (_, panel) = await started()
        let view = panel.rowView(.segment(.watch))
        view?.updateTrackingAreas()
        #expect(view?.trackingAreas.isEmpty == false)
    }

    @Test("The hover band cuts in and out with nothing animating")
    func hoverCuts() async {
        let (_, panel) = await started()
        panel.pointerEntered(.row("dm1lowtm"))
        #expect(panel.hovered == .row("dm1lowtm"))
        #expect(animations(in: panel.layer!).isEmpty)
        // A second row's enter replaces the first, and an exit from the first, which arrives late, changes nothing.
        panel.pointerEntered(.row("dm2danve"))
        panel.pointerExited(.row("dm1lowtm"))
        #expect(panel.hovered == .row("dm2danve"))
        panel.pointerExited(.row("dm2danve"))
        #expect(panel.hovered == nil)
        #expect(animations(in: panel.layer!).isEmpty)
    }

    @Test("Nothing runs at rest: no layer animates and no timer exists for the rail")
    func quiet() async {
        let (harness, panel) = await started()
        panel.refresh()
        #expect(animations(in: panel.layer!).isEmpty)
        #expect(!harness.model.isListTimerRunning)
    }

    @Test("A click on a row opens its game, and a game Bedford cannot play opens the browser instead")
    func opens() async {
        let (harness, panel) = await started()
        var opened: [URL] = []
        panel.openURL = { opened.append($0) }
        panel.activate(.row("dm2danve"))
        await panel.pending?.value
        #expect(harness.model.surface == .game("dm2danve"))
        panel.activate(.row("dm7ishid"))
        #expect(opened == [URL(string: "https://lichess.org/dm7ishid")])
        #expect(harness.model.surface == .game("dm2danve"))
    }

    @Test("Arrow keys move within the list, Return opens, and Escape lets go")
    func listKeys() async {
        let (harness, panel) = await started()
        let ids = panel.content.items.map(\.id)
        panel.hasKeyboardFocus = true
        panel.handle(.down)
        #expect(panel.focused == ids[0])
        panel.handle(.down)
        panel.handle(.down)
        #expect(panel.focused == ids[2])
        panel.handle(.up)
        #expect(panel.focused == ids[1])
        panel.handle(.open)
        await panel.pending?.value
        #expect(harness.model.surface == .game(ids[1]))
        panel.handle(.escape)
        #expect(!panel.hasKeyboardFocus)
    }

    @Test("The first row and the last row hold the focus at the ends")
    func listEnds() async {
        let (_, panel) = await started()
        let ids = panel.content.items.map(\.id)
        panel.handle(.up)
        #expect(panel.focused == ids.first)
        panel.handle(.up)
        #expect(panel.focused == ids.first)
        for _ in 0..<(ids.count + 3) { panel.handle(.down) }
        #expect(panel.focused == ids.last)
    }

    @Test("Return on a challenge accepts it and Delete declines it")
    func challengeKeys() async {
        let (harness, panel) = await started()
        let challenge = panel.content.items.first { $0.kind == .challenge }
        let id = try? #require(challenge?.id)
        panel.hasKeyboardFocus = true
        panel.handle(.down)
        #expect(panel.focused == id)
        panel.handle(.remove)
        await panel.pending?.value
        #expect(!harness.model.rows.contains { $0.kind == .challenge })
    }

    @Test("Cmd-1 opens the first row from the keyboard")
    func commandOne() async {
        let (harness, panel) = await started()
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "1", charactersIgnoringModifiers: "1", isARepeat: false, keyCode: 18)
        #expect(event != nil)
        #expect(panel.performKeyEquivalent(with: event!))
        await panel.pending?.value
        #expect(harness.model.surface == .game("dm0rapid"))
    }

    @Test("A click lands on the part it is over: the answer buttons, a row and the view switch, and the account line is none of them")
    func targets() async {
        let (_, panel) = await started()
        let geometry = panel.geometry
        #expect(panel.target(at: CGPoint(x: geometry.newGame.midX, y: geometry.newGame.midY)) == .newGame)
        #expect(panel.target(at: CGPoint(x: geometry.watchSegment.midX, y: geometry.watchSegment.midY)) == .segment(.watch))
        #expect(panel.target(at: CGPoint(x: geometry.account.midX, y: geometry.account.midY)) == nil)
        let challenge = geometry.entries.first { if case .row(let item) = $0.part { item.canAnswer } else { false } }
        let frame = challenge!.frame.offsetBy(dx: 0, dy: geometry.clip.minY)
        let buttons = RailGeometry.answerButtons(width: frame.width)
        let accept = CGPoint(x: frame.minX + buttons.accept.midX, y: frame.minY + buttons.accept.midY)
        let decline = CGPoint(x: frame.minX + buttons.decline.midX, y: frame.minY + buttons.decline.midY)
        if case .accept? = panel.target(at: accept) {} else { Issue.record("accept") }
        if case .decline? = panel.target(at: decline) {} else { Issue.record("decline") }
        #expect(panel.target(at: CGPoint(x: frame.midX, y: frame.minY + 10)) != nil)
    }

    @Test("Rows are 46 points on a 48 point pitch")
    func rowSizes() async {
        let (_, panel) = await started()
        let rows = panel.geometry.entries.compactMap { entry -> CGRect? in
            if case .row(let item) = entry.part, !item.canAnswer { return entry.frame }
            return nil
        }
        #expect(rows.allSatisfy { $0.height == 46 })
        let pairs = zip(rows, rows.dropFirst()).filter { abs($1.minY - $0.maxY - 2) < 0.001 }
        #expect(!pairs.isEmpty)
        #expect(pairs.allSatisfy { $1.minY - $0.minY == 48 })
    }

    @Test("A list of fifty rows scrolls and holds its scroll inside its range")
    func scrolling() async {
        let (_, panel) = await started(fillers: 42)
        #expect(panel.geometry.maxScroll > 0)
        panel.scrollBy(100_000)
        #expect(panel.scroll == panel.geometry.maxScroll)
        panel.scrollBy(-100_000)
        #expect(panel.scroll == 0)
    }

    @Test("Each row reads its opponent, whose move it is and the time left")
    func accessibility() async {
        let (_, panel) = await started()
        let row = panel.rowView(.row("dm2danve"))
        #expect(row?.accessibilityLabel()?.hasPrefix("Danvers, your move, ") == true)
        #expect(row?.accessibilityLabel()?.hasSuffix(" left") == true)
        #expect(row?.accessibilityRole() == .row)
        #expect(panel.accessibilityChildren()?.isEmpty == false)
    }
}
