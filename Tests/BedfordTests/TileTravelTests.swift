import AppKit
import Foundation
import QuartzCore
import Testing

@testable import BedfordApp

@MainActor
@Suite("A board grows from its tile and shrinks back", .serialized)
struct TileTravelTests {
    private func animations(in layer: CALayer?) -> [String] {
        guard let layer else { return [] }
        var found = layer.animationKeys() ?? []
        for child in layer.sublayers ?? [] { found += animations(in: child) }
        return found
    }

    private func moving() async -> StageRig {
        let rig = await StageRig()
        rig.stage.reduceMotionOverride = false
        await settle()
        rig.stage.sync()
        return rig
    }

    private func openFromTile(_ rig: StageRig, _ id: String) async {
        rig.stage.overview.tileSelect(id)
        rig.stage.overview.openTarget()
        await rig.stage.overview.pending?.value
        _ = await eventually { rig.model.play != nil }
        rig.stage.sync()
    }

    private func key(_ rig: StageRig, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: rig.window.windowNumber,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
    }

    @Test("The path runs from the tile's square to the board's, and the grid clears as the board arrives")
    func path() {
        let travel = TileTravel(tile: CGRect(x: 100, y: 80, width: 200, height: 200), rest: CGRect(x: 400, y: 50, width: 800, height: 800))
        #expect(travel.rect(at: 0) == travel.tile)
        #expect(travel.rect(at: 1) == travel.rest)
        #expect(CATransform3DIsIdentity(travel.transform(at: 1)))
        #expect(travel.gridOpacity(at: 0) == 1 && travel.gridOpacity(at: 1) == 0)
        let half = travel.rect(at: 0.5)
        #expect(half.width == 500 && half.midX == 500 && half.midY == 315)
        #expect(travel.transform(at: 0).m11 == 0.25)
    }

    @Test("Opening from a tile starts at the tile in the stage's coordinates and ends at the board, which never moves")
    func opening() async {
        let rig = await moving()
        let stage = rig.stage
        let board = stage.boardView.frame
        let tile = stage.tileRect(of: "dm1lowtm")
        #expect(tile != nil)
        await openFromTile(rig, "dm1lowtm")
        #expect(stage.travelDirection == .opening)
        #expect(stage.travelPath?.tile == tile)
        #expect(stage.travelPath?.rest == board)
        #expect(stage.boardView.frame == board)
        #expect(stage.boardView.layer?.animationKeys() == [StageView.travelKey])
        #expect(stage.overviewContainer.layer?.animationKeys() == [StageView.travelKey])
        #expect(!stage.boardView.isHidden && !stage.overviewContainer.isHidden)
        #expect(stage.topStrip.isHidden && stage.bottomStrip.isHidden && stage.statusLine.isHidden && stage.coordinates.isHidden)
        stage.landTravel()
        #expect(!stage.isTravelling)
        #expect(stage.overviewContainer.isHidden && !stage.boardView.isHidden)
        #expect(!stage.topStrip.isHidden && !stage.bottomStrip.isHidden && !stage.statusLine.isHidden && !stage.coordinates.isHidden)
    }

    @Test("Nothing animates after landing: no animation, an identity transform, the anchor and the order as they were")
    func quietAtRest() async {
        let rig = await moving()
        let stage = rig.stage
        let anchor = stage.boardView.layer?.anchorPoint
        let order = stage.subviews
        await openFromTile(rig, "dm1lowtm")
        #expect(stage.isTravelling)
        stage.landTravel()
        #expect((animations(in: stage.overviewContainer.layer) + animations(in: stage.boardView.layer)).isEmpty, "the rail's rows may still glide into their new order")
        #expect(stage.boardView.layer.map { CATransform3DIsIdentity($0.transform) } == true)
        #expect(stage.boardView.layer?.anchorPoint == anchor)
        #expect(stage.boardView.layer?.frame == stage.boardView.frame)
        #expect(stage.overviewContainer.layer?.opacity == 1)
        #expect(stage.subviews == order)
        #expect(stage.travelRun == nil && stage.tileHint == nil)
    }

    @Test("Reduce Motion cuts: nothing travels")
    func reduceMotion() async {
        // Set before the first sync, so no glide left over from a setup with motion is still running at the check.
        let rig = await StageRig()
        rig.stage.reduceMotionOverride = true
        await settle()
        rig.stage.sync()
        await openFromTile(rig, "dm1lowtm")
        #expect(!rig.stage.isTravelling)
        #expect(animations(in: rig.stage.layer).isEmpty)
        #expect(!rig.stage.boardView.isHidden && rig.stage.overviewContainer.isHidden)
    }

    @Test("A way in that is not a tile cuts")
    func notATile() async {
        let rig = await moving()
        #expect(await rig.model.openGame(id: "dm1lowtm"))
        _ = await eventually { rig.model.play != nil }
        rig.stage.sync()
        #expect(!rig.stage.isTravelling)
        #expect(rig.stage.overviewContainer.isHidden && !rig.stage.boardView.isHidden)
    }

    @Test("An open the lock or the list refuses does not travel, and the hint is gone")
    func refused() async {
        let rig = await moving()
        rig.stage.tileWillOpen("dm1lowtm")
        rig.stage.tileOpenEnded()
        #expect(rig.stage.tileHint == nil)
        rig.stage.sync()
        #expect(!rig.stage.isTravelling)
        #expect(rig.model.surface == .overview && !rig.stage.overviewContainer.isHidden)
    }

    @Test("Closing shrinks the board into its tile, and landing leaves the overview as a cut would")
    func closing() async {
        let rig = await moving()
        let stage = rig.stage
        await openFromTile(rig, "dm1lowtm")
        stage.landTravel()
        let tile = stage.tileRect(of: "dm1lowtm")
        await rig.model.openOverview()
        stage.sync()
        #expect(stage.travelDirection == .closing)
        #expect(stage.travelPath?.tile == tile)
        #expect(!stage.boardView.isHidden && !stage.overviewContainer.isHidden)
        #expect(stage.topStrip.isHidden && stage.statusLine.isHidden)
        stage.landTravel()
        #expect(stage.boardView.isHidden && !stage.overviewContainer.isHidden && !stage.isTravelling)
        #expect((animations(in: stage.overviewContainer.layer) + animations(in: stage.boardView.layer)).isEmpty, "the rail's rows may still glide into their new order")
    }

    @Test("Closing with the tile out of view cuts")
    func tileOutOfView() async {
        let harness = Harness.make(fillers: 40)
        await harness.model.start()
        let stage = StageView(model: harness.model, frame: CGRect(x: 0, y: 0, width: 1512, height: 944))
        let window = NSWindow(contentRect: stage.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = stage
        stage.scaleOverride = 2
        stage.reduceMotionOverride = false
        stage.layOut(in: stage.frame)
        stage.sync()
        await settle()
        #expect(await harness.model.openGame(id: "dm1lowtm"))
        _ = await eventually { harness.model.play != nil }
        stage.sync()
        for _ in 0..<60 { stage.overview.moveTarget(.down) }
        #expect(stage.overview.scroll > 0)
        #expect(stage.tileRect(of: "dm1lowtm") == nil)
        await harness.model.openOverview()
        stage.sync()
        #expect(!stage.isTravelling)
        #expect(stage.boardView.isHidden && !stage.overviewContainer.isHidden)
        withExtendedLifetime(window) {}
    }

    @Test("The visible and hidden parts after a travel equal those after a cut")
    func sameEndState() async {
        func parts(_ rig: StageRig) -> [Bool] {
            let s = rig.stage
            return [s.boardView, s.overviewContainer, s.topStrip, s.bottomStrip, s.statusLine, s.coordinates, s.railContainer].map(\.isHidden)
        }
        let travelled = await moving()
        await openFromTile(travelled, "dm1lowtm")
        travelled.stage.landTravel()
        let opened = parts(travelled)
        await travelled.model.openOverview()
        travelled.stage.sync()
        travelled.stage.landTravel()
        let closed = parts(travelled)

        let cut = await moving()
        cut.stage.reduceMotionOverride = true
        await openFromTile(cut, "dm1lowtm")
        #expect(parts(cut) == opened)
        await cut.model.openOverview()
        cut.stage.sync()
        #expect(parts(cut) == closed)
    }

    @Test("A reverse in flight carries on from where the picture is, with one travel at a time")
    func reverse() async {
        let rig = await moving()
        let stage = rig.stage
        await openFromTile(rig, "dm1lowtm")
        let first = stage.travelRun?.token
        let order = stage.travelRun?.order
        await rig.model.openOverview()
        stage.sync()
        #expect(stage.travelDirection == .closing)
        #expect(stage.travelRun?.token != first)
        #expect(stage.travelRun?.order == order)
        #expect(stage.boardView.layer?.animationKeys() == [StageView.travelKey])
        stage.landTravel()
        #expect(stage.subviews == order)
    }

    @Test("A key lands the travel at once, and a command key leaves it be")
    func inputLands() async {
        let rig = await moving()
        let stage = rig.stage
        await openFromTile(rig, "dm1lowtm")
        stage.travelInput(key(rig, flags: .command))
        #expect(stage.isTravelling)
        stage.travelInput(key(rig))
        #expect(!stage.isTravelling)
        #expect((animations(in: stage.overviewContainer.layer) + animations(in: stage.boardView.layer)).isEmpty, "the rail's rows may still glide into their new order")
        #expect(stage.overviewContainer.isHidden && !stage.statusLine.isHidden)
    }

    @Test("A press on the board lands the travel, and a press in the sidebar does not")
    func pressLands() async {
        let rig = await moving()
        let stage = rig.stage
        await openFromTile(rig, "dm1lowtm")
        func press(at point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: stage.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: rig.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        stage.travelInput(press(at: CGPoint(x: 20, y: 20)))
        #expect(stage.isTravelling)
        stage.travelInput(press(at: CGPoint(x: stage.boardView.frame.midX, y: stage.boardView.frame.midY)))
        #expect(!stage.isTravelling)
    }

    @Test("The picture that travels is the board's own at landing, so a lock that closes a game shows no travel")
    func lockedOpenShowsNothing() async {
        let rig = await moving()
        rig.stage.tileWillOpen("dm0rapid")
        await rig.model.openOverview()
        rig.stage.tileOpenEnded()
        rig.stage.sync()
        #expect(rig.stage.tileHint == nil && !rig.stage.isTravelling)
    }

    @Test("The preview draws the opening at a pose with nothing animating")
    func preview() async {
        let rig = await StageRig(open: "dm1lowtm")
        rig.stage.layoutSubtreeIfNeeded()
        #expect(rig.stage.previewTravel(at: 0.5, of: "dm1lowtm"))
        rig.stage.sync()
        #expect(rig.stage.isTravelling)
        #expect(animations(in: rig.stage.layer).isEmpty)
        rig.stage.landTravel()
        #expect(!rig.stage.isTravelling)
    }
}
