import AppKit
import Foundation
import Testing

@testable import BedfordApp

@MainActor
@Suite("The joined window")
struct JoinTests {
    @Test("The rail, the game container holding Moves, and the overview sit in the stage's rectangles")
    func placement() async {
        let rig = await StageRig()
        let g = rig.stage.geometry
        #expect(rig.stage.rail.superview === rig.stage.railContainer)
        #expect(rig.stage.record.superview === rig.stage.column)
        #expect(rig.stage.overview.superview === rig.stage.overviewContainer)
        #expect(rig.stage.rail.frame.size == g.rail.size)
        #expect(rig.stage.overview.frame.size == g.pageBody.size)
        #expect(rig.stage.overlays.frame == rig.stage.bounds)
    }

    @Test("The board does not move when a game opens or the sidebar and Moves hide")
    func boardStays() async {
        let rig = await StageRig()
        let before = rig.stage.boardView.frame
        _ = await rig.model.openGame(id: "dm1lowtm")
        _ = await eventually { rig.model.play != nil }
        rig.stage.sync()
        rig.model.toggleRail()
        rig.model.toggleRecord()
        rig.stage.sync()
        #expect(rig.stage.boardView.frame == before)
    }

    @Test("Signed out, the main area asks to sign in, and signed in it shows the overview")
    func signedOut() async {
        let out = await StageRig(signedIn: false)
        #expect(!out.stage.signedOut.isHidden)
        #expect(out.stage.overview.isHidden)
        let signedIn = await StageRig()
        #expect(signedIn.stage.signedOut.isHidden)
        #expect(!signedIn.stage.overview.isHidden)
    }

    @Test("With no game open the overview takes the keyboard")
    func overviewFocus() async {
        let rig = await StageRig()
        rig.window.makeFirstResponder(nil)
        rig.stage.sync()
        #expect(rig.window.firstResponder === rig.stage.overview)
    }

    @Test("An overlay is opened by a command and tells the stage")
    func overlayOpens() async {
        let rig = await StageRig()
        rig.stage.overlays.present(.palette)
        #expect(rig.stage.overlayIsOpen)
        rig.stage.overlays.dismiss()
        #expect(!rig.stage.overlayIsOpen)
    }

    @Test("The command line names a state or says what is wrong")
    func options() {
        let good = LaunchOptions(["Bedford", "--snapshot", "/tmp/a.png", "--size", "1512x944", "--scale", "1", "--state", "game", "--day"])
        guard case .snapshot(let request) = good.mode else { Issue.record("not a snapshot"); return }
        #expect(request.size == CGSize(width: 1512, height: 944))
        #expect(request.scale == 1)
        #expect(request.day)
        #expect(LaunchOptions(["Bedford", "--snapshot", "/tmp/a.png", "--state", "nope"]).problem != nil)
        #expect(LaunchOptions(["Bedford", "--snapshot", "/tmp/a.png", "--state", "game", "--size", "wide"]).problem != nil)
        if case .selfPlay = LaunchOptions(["Bedford", "--selfplay"]).mode {} else { Issue.record("not selfplay") }
        for line in [["Bedford"], ["Bedford", "--demo"], ["Bedford", "--lock", "position"]] {
            if case .app = LaunchOptions(line).mode {} else { Issue.record("not the app: \(line)") }
            #expect(LaunchOptions(line).problem == nil)
        }
    }

    @Test("A full game plays offline and every move agrees")
    func selfPlay() async {
        #expect(await SelfPlay.run() == 0)
    }
}
