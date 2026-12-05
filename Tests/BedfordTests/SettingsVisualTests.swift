import AppKit
import Design
import Testing

@testable import BedfordApp

@MainActor
@Suite("Settings with pictures, scrolling and updates")
struct SettingsVisualTests {
    private let tall = CGSize(width: 1512, height: 2400)

    @Test("The app icon row shows each icon as a picture over its name, and a click chooses it")
    func icons() {
        let harness = Harness.make()
        let settings = OverlaySettings(defaults: nil)
        let card = SettingsCard(model: harness.model, settings: settings)
        card.place(in: tall)
        let picker = card.iconPicker
        #expect(picker.names == AppIconChoice.allCases.map(\.title))
        #expect(picker.tiles.allSatisfy { $0.picture.contents != nil })
        picker.choose(index: 2)
        #expect(settings.appIcon == AppIconChoice.allCases[2])
        #expect(picker.selected == 2)
        picker.choose(index: 0)
    }

    @Test("The board theme row shows each theme as a small board in its own matte, over its name")
    func themes() throws {
        let harness = Harness.make()
        let card = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        card.place(in: tall)
        let picker = card.themePicker
        #expect(picker.names == BoardTheme.allCases.map(\.name))
        let first = try #require(picker.tiles.first?.picture)
        #expect(first.backgroundColor == BoardTheme.allCases[0].colors.matte.cgColor())
        #expect(first.sublayers?.first?.sublayers?.count == 16 + 2)
        let sand = try #require(BoardTheme.allCases.firstIndex(of: .sand))
        picker.choose(index: sand)
        #expect(harness.model.defaultBoardTheme == .sand)
        #expect(picker.selected == sand)
    }

    @Test("Arrow keys move the choice, and VoiceOver hears a radio group of the names")
    func keys() {
        let picker = TilePicker(label: "App icon", tiles: AppIconChoice.allCases.map { .init(name: $0.title, picture: CALayer()) }, pictureSize: CGSize(width: 64, height: 64))
        var chosen: [Int] = []
        picker.onChoose = { chosen.append($0) }
        #expect(picker.keyed(124))
        #expect(picker.keyed(124))
        #expect(picker.keyed(123))
        #expect(chosen == [1, 2, 1])
        #expect(picker.accessibilityRole() == .radioGroup)
        #expect((picker.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() } == picker.names)
    }

    @Test("In a short window the card fits and its body scrolls, and in a tall one nothing scrolls")
    func scrolls() {
        let harness = Harness.make()
        let small = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        let size = StageLayout.minimumContentSize
        small.place(in: size)
        #expect(CGRect(origin: .zero, size: size).contains(small.frame))
        #expect(small.bodyScrolls)
        let big = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        big.place(in: tall)
        #expect(!big.bodyScrolls)
    }

    @Test("Reaching a control below the fold scrolls it into view")
    func reveal() throws {
        let harness = Harness.make()
        let card = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        card.place(in: StageLayout.minimumContentSize)
        let last = try #require(card.tabStops.last { $0 !== card.doneButton })
        card.reveal(last)
        #expect(card.visibleBody.insetBy(dx: -1, dy: -1).contains(last.frame))
    }

    @Test("A body that scrolls fades at the edge with more beyond it, and nowhere when it all fits")
    func fades() throws {
        let harness = Harness.make()
        let card = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        card.place(in: StageLayout.minimumContentSize)
        #expect(card.fadedEdges == (top: false, bottom: true))
        let last = try #require(card.tabStops.last { $0 !== card.doneButton })
        card.reveal(last)
        #expect(card.fadedEdges.top)
        card.place(in: tall)
        #expect(card.fadedEdges == (top: false, bottom: false))
    }

    @Test("Every tile's name is drawn above the ring, the chosen one included")
    func namesAboveRing() {
        let picker = TilePicker.appIcons()
        picker.frame = CGRect(x: 0, y: 0, width: 460, height: TilePicker.height(picture: picker.pictureSize))
        picker.layoutSubtreeIfNeeded()
        #expect(picker.nameItems.map { $0.text } == picker.names)
        #expect(picker.subviews.contains { $0 is OverlayTextPlate })
    }

    @Test("A release build offers Check for Updates beside the version, and pressing it checks")
    func updates() {
        var checked = 0
        Updates.checkOverride = { checked += 1 }
        defer { Updates.checkOverride = nil }
        let harness = Harness.make()
        let card = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        card.place(in: tall)
        #expect(card.updatesButton.title == "Check for Updates…")
        #expect(!card.updatesButton.isHidden)
        #expect(card.tabStops.contains { $0 === card.updatesButton })
        card.updatesButton.onPress?()
        #expect(checked == 1)
        #expect(card.versionLine.hasPrefix("Bedford "))
    }

    @Test("A build made on this Mac shows no Check for Updates")
    func noUpdates() {
        Updates.checkOverride = nil
        let harness = Harness.make()
        let card = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        card.place(in: tall)
        #expect(card.updatesButton.isHidden)
        #expect(!card.tabStops.contains { $0 === card.updatesButton })
    }
}
