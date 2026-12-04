import AppKit
import Design
import Foundation
import QuartzCore
import Testing

@testable import BedfordApp

@MainActor
@Suite("The wordmark and its plate")
struct WordmarkTests {
    private func sourcePaths() throws -> [String] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let svg = try String(contentsOf: root.appending(path: "Resources/bedford-wordmark.svg"), encoding: .utf8)
        return svg.components(separatedBy: " d=\"").dropFirst().compactMap { $0.components(separatedBy: "\"").first }
    }

    @Test("The layer draws the seven paths of the SVG as written")
    func pathsMatchTheFile() throws {
        let source = try sourcePaths()
        #expect(source.count == 7)
        #expect(WordmarkLayer.pathData == source)
    }

    @Test("The drawing is 110.218 by 22.163 points")
    func box() throws {
        let layer = WordmarkLayer()
        let path = try #require(layer.path)
        #expect(abs(path.boundingBoxOfPath.width - 110.218) < 0.01)
        #expect(abs(path.boundingBoxOfPath.height - 22.163) < 0.01)
        #expect(layer.bounds.origin == .zero)
        #expect(abs(layer.bounds.width - 110.218) < 0.01 && abs(layer.bounds.height - 22.163) < 0.01)
        #expect(layer.fillRule == .nonZero)
    }

    @Test("The centroid of the filled area, counters out, is the optical center")
    func opticalCenter() throws {
        var area = 0.0, sumX = 0.0, sumY = 0.0
        for data in WordmarkLayer.pathData {
            var polygons: [[CGPoint]] = []
            var current = CGPoint.zero
            for element in try SVGPathData.parse(data) {
                switch element {
                case .move(let point):
                    polygons.append([point])
                    current = point
                case .line(let point):
                    polygons[polygons.count - 1].append(point)
                    current = point
                case .curve(let a, let b, let end):
                    for step in 1...400 {
                        let t = CGFloat(step) / 400, u = 1 - t
                        polygons[polygons.count - 1].append(CGPoint(
                            x: u * u * u * current.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * end.x,
                            y: u * u * u * current.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * end.y))
                    }
                    current = end
                case .close: break
                }
            }
            for polygon in polygons {
                for (from, to) in zip(polygon, polygon.dropFirst() + [polygon[0]]) {
                    let cross = Double(from.x * to.y - to.x * from.y)
                    area += cross / 2
                    sumX += Double(from.x + to.x) * cross
                    sumY += Double(from.y + to.y) * cross
                }
            }
        }
        #expect(abs(sumX / (6 * area) - 54.644) < 0.01, "measured \(sumX / (6 * area))")
        #expect(abs(sumY / (6 * area) - 12.601) < 0.01, "measured \(sumY / (6 * area))")
        #expect(Metrics.Plate.opticalCenter == CGPoint(x: 54.644, y: 12.601))
    }

    @Test("Only absolute M, L, H, V, C and Z are read")
    func parser() throws {
        #expect(try SVGPathData.parse("M1 2L3 4H5V6C7 8 9 10 11 12Z").count == 6)
        #expect(throws: SVGPathError.self) { try SVGPathData.parse("m1 2") }
        #expect(throws: SVGPathError.self) { try SVGPathData.parse("M0 0 Q1 1 2 2") }
        #expect(throws: SVGPathError.self) { try SVGPathData.parse("L1 1") }
    }

    @Test("A tree that is not flipped turns the drawing upright")
    func upright() throws {
        let flipped = CALayer(), plain = CALayer()
        flipped.isGeometryFlipped = true
        let down = WordmarkLayer(), up = WordmarkLayer()
        flipped.addSublayer(down)
        plain.addSublayer(up)
        down.layoutIfNeeded()
        up.layoutIfNeeded()
        let height = up.bounds.height
        let stemTop = CGPoint(x: 108, y: 2)
        #expect(try #require(down.path).contains(stemTop))
        #expect(try #require(up.path).contains(CGPoint(x: stemTop.x, y: height - stemTop.y)))
        #expect(!(try #require(up.path).contains(stemTop)))
    }

    // MARK: The plate

    private func panel(width: CGFloat = 218, height: CGFloat = 924, scale: CGFloat = 2, _ appearance: Design.Appearance = .graphite)
        async -> (Harness, RailPanel)
    {
        let harness = Harness.make()
        await harness.model.start()
        let panel = RailPanel(model: harness.model)
        panel.appearanceOverride = appearance
        panel.scaleOverride = scale
        panel.place(in: CGRect(x: 0, y: 0, width: width, height: height))
        panel.layout()
        return (harness, panel)
    }

    @Test("The plate is the card's foot at the formula's height, with its top edge on a device pixel", arguments: [200, 218, 277, 320])
    func plateRect(width: Int) {
        for scale: CGFloat in [1, 2, 3] {
            let card = CGSize(width: CGFloat(width), height: 924)
            let rect = WordmarkPlate.rect(in: card, scale: scale)
            #expect(rect.minX == 0 && rect.width == card.width && rect.maxY == card.height)
            #expect(abs(rect.minY * scale - (rect.minY * scale).rounded()) < 1e-9)
            #expect(abs(rect.height - 93.885) <= 0.5 / scale + 0.01, "\(width) at \(scale)x: \(rect.height)")
        }
        #expect(WordmarkPlate.rect(in: CGSize(width: 200, height: 60), scale: 2) == CGRect(x: 0, y: 0, width: 200, height: 60))
    }

    @Test("The wordmark's optical center sits at the plate's center and its size never changes", arguments: [200, 218, 277, 320])
    func origin(width: Int) async {
        let (_, panel) = await panel(width: CGFloat(width))
        let plate = panel.plate
        let center = Metrics.Plate.opticalCenter
        #expect(plate.frame == panel.geometry.plate)
        #expect(abs(plate.wordmark.frame.minX + center.x - plate.frame.width / 2) < 1e-6)
        #expect(abs(plate.wordmark.frame.minY + center.y - plate.frame.height / 2) < 1e-6)
        #expect(abs(plate.wordmark.bounds.width - 110.218) < 0.01)
    }

    @Test("The plate takes the opposite palette and the wordmark its text, and a change recolors both at once")
    func colors() async {
        let (_, panel) = await panel(.graphite)
        let plate = panel.plate
        #expect(plate.foot.fillColor == Design.Appearance.day.colors.surface.cgColor())
        #expect(plate.wordmark.fillColor == Design.Appearance.day.colors.text.cgColor())
        panel.appearanceOverride = .day
        #expect(plate.foot.fillColor == Design.Appearance.graphite.colors.surface.cgColor())
        #expect(plate.wordmark.fillColor == Design.Appearance.graphite.colors.text.cgColor())
    }

    private func mouse(_ type: NSEvent.EventType, _ button: NSView, in window: NSWindow, at point: CGPoint? = nil) -> NSEvent {
        let local = point ?? CGPoint(x: button.bounds.midX, y: button.bounds.midY)
        let location = button.convert(local, to: nil)
        if type == .mouseEntered || type == .mouseExited {
            return NSEvent.enterExitEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil)!
        }
        return NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    @Test("At rest the plate takes the other palette's surface; hovered it cuts through three theme colors and comes back",
          arguments: [Design.Appearance.graphite])
    func states(appearance: Design.Appearance) async {
        let rig = await StageRig(appearance: appearance)
        let rail = rig.stage.rail, hover = rail.plateHover, plate = rail.plate
        let other = appearance.opposite.colors
        let hues = WordmarkPlate.hues
        #expect(plate.foot.fillColor == other.surface.cgColor())
        let start = WordmarkPlate.nextHue
        hover.mouseEntered(with: mouse(.mouseEntered, hover, in: rig.window))
        #expect(hover.isHovered && plate.isHighlighted)
        #expect(plate.foot.fillColor == hues[start].fill.cgColor() && plate.wordmark.fillColor == hues[start].mark.cgColor())
        let third = hues[(start + 2) % hues.count]
        #expect(await eventually { plate.foot.fillColor == third.fill.cgColor() })
        #expect(plate.wordmark.fillColor == third.mark.cgColor())
        #expect(plate.animationKeys() == nil && plate.foot.animationKeys() == nil && plate.wordmark.animationKeys() == nil)
        hover.mouseExited(with: mouse(.mouseExited, hover, in: rig.window))
        #expect(plate.foot.fillColor == other.surface.cgColor() && plate.wordmark.fillColor == other.text.cgColor())
    }

    @Test("The gear is the settings button: focus rings it closely, and it sits at the right of the account line")
    func gear() async {
        let rig = await StageRig()
        let rail = rig.stage.rail, button = rail.settingsButton
        #expect(rail.focusSettings())
        #expect(button.hasFocus)
        #expect(button.ring.borderWidth == 1.5)
        #expect(button.ring.frame == button.bounds.insetBy(dx: 2, dy: 2))
        let account = rail.geometry.account
        #expect(button.frame.maxX <= account.maxX && button.frame.minY >= account.minY && button.frame.midX > account.midX)
        #expect(!rail.plate.isHighlighted)
    }

    @Test("A click on the gear opens settings")
    func click() async {
        let rig = await StageRig()
        let button = rig.stage.rail.settingsButton
        button.mouseDown(with: mouse(.leftMouseDown, button, in: rig.window))
        button.mouseUp(with: mouse(.leftMouseUp, button, in: rig.window))
        #expect(await eventually { rig.stage.overlays.presented == .settings })
    }

    @Test("Return and Space on the focused gear open settings", arguments: [UInt16(36), 49])
    func keys(code: UInt16) async {
        let rig = await StageRig()
        let rail = rig.stage.rail
        #expect(rail.focusSettings())
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: rig.window.windowNumber, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        rail.settingsButton.keyDown(with: event)
        #expect(await eventually { rig.stage.overlays.presented == .settings })
    }

    @Test("The plate opens nothing, and the corners the card cuts away are not part of its hover")
    func corners() async throws {
        let rig = await StageRig()
        let rail = rig.stage.rail, hover = rail.plateHover
        let plate = rail.geometry.plate
        func hit(_ point: CGPoint) -> NSView? { rail.hitTest(rail.convert(point, to: rail.superview)) }
        #expect(hit(CGPoint(x: plate.midX, y: plate.midY)) === hover)
        #expect(hit(CGPoint(x: plate.minX + 0.5, y: plate.maxY - 0.5)) !== hover)
        #expect(hit(CGPoint(x: plate.maxX - 0.5, y: plate.maxY - 0.5)) !== hover)
        #expect(!hover.isAccessibilityElement())
        rail.mouseDown(with: mouse(.leftMouseDown, hover, in: rig.window))
        rail.mouseUp(with: mouse(.leftMouseUp, hover, in: rig.window))
        await settle()
        #expect(rig.stage.overlays.presented != .settings)
    }

    @Test("The gear is a button labeled Settings and the account line is not a button")
    func accessibility() async {
        let (_, panel) = await panel()
        #expect(panel.settingsButton.accessibilityRole() == .button)
        #expect(panel.settingsButton.accessibilityLabel() == "Settings")
        let account = panel.geometry.account
        #expect(panel.target(at: CGPoint(x: account.midX, y: account.midY)) == nil)
        let view = panel.subviews.first { $0 is AccountLineView }
        #expect(view?.accessibilityRole() == .staticText)
        #expect(view?.hitTest(CGPoint(x: 5, y: 5)) == nil)
        #expect(panel.subviews.compactMap { $0 as? RailRowView }.allSatisfy { $0.accessibilityRole() != .button || $0.frame != account })
    }

    @Test("The list stops above the account line, which sits directly on the plate", arguments: [200, 218, 320])
    func listStops(width: Int) async {
        let (_, panel) = await panel(width: CGFloat(width))
        let geometry = panel.geometry
        #expect(geometry.clip.maxY <= geometry.account.minY)
        #expect(geometry.account.maxY == geometry.plate.minY)
        #expect(geometry.plate.maxY == 924)
    }

    @Test("The account line keeps its hairline and drops the settings key")
    func accountLine() async throws {
        let (_, panel) = await panel()
        let account = panel.geometry.account
        let divider = try #require(panel.layer?.sublayers?.first { $0.frame.minY == account.minY && $0.frame.height == 1 })
        #expect(divider.frame.width == account.width - 32)
        func texts(_ layer: CALayer) -> [String] {
            (layer.sublayers ?? []).flatMap { texts($0) } + [((layer as? CATextLayer)?.string as? String) ?? ""]
        }
        #expect(!texts(panel.layer!).contains { $0.contains("⌘,") || $0.contains("Cmd-,") || $0.lowercased().contains("comma") })
    }

    @Test("Tab reaches the gear last, after the sidebar's list, and Shift-Tab goes back to the list")
    func tab() async {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        #expect(rig.window.makeFirstResponder(stage.boardView))
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stage.column.chips)
        #expect(stage.rail.focusSettings())
        #expect(rig.window.firstResponder === stage.rail.settingsButton)
        #expect(!stage.rail.hasKeyboardFocus)
        stage.moveFocus(backwards: true)
        #expect(rig.window.firstResponder === stage.rail)
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stage.rail.settingsButton)
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stage.boardView)
    }

    @Test("With no game open Tab goes from the list to the gear")
    func tabOverview() async {
        let rig = await StageRig()
        let stage = rig.stage
        #expect(stage.rail.focusList())
        stage.moveFocus(backwards: false)
        #expect(rig.window.firstResponder === stage.rail.settingsButton)
    }
}
