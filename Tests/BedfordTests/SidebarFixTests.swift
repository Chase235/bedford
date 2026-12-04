import AppKit
import Design
import Foundation
import Testing

@testable import BedfordApp

@MainActor
@Suite("The sidebar, after review")
struct SidebarFixTests {
    private func rig(size: CGSize = CGSize(width: 1512, height: 944), open id: String? = "dm1lowtm") async -> StageRig {
        await StageRig(size: size, open: id)
    }

    // MARK: Focus

    @Test("Hiding the sidebar while the gear, the Moves line or the list holds the keyboard gives it to the board",
          arguments: ["gear", "line", "list"])
    func hideSidebar(holder: String) async throws {
        let rig = await rig()
        let stage = rig.stage
        switch holder {
        case "gear": #expect(stage.rail.focusSettings())
        case "line": #expect(stage.rail.focusMovesLine())
        default: #expect(stage.rail.focusList())
        }
        rig.model.toggleRail()
        stage.sync()
        #expect(rig.window.firstResponder === stage.boardView)
    }

    @Test("Hiding the sidebar on the overview gives the keyboard to the overview")
    func hideSidebarOverview() async throws {
        let rig = await rig(open: nil)
        let stage = rig.stage
        #expect(stage.rail.focusSettings())
        rig.model.toggleRail()
        stage.sync()
        #expect(rig.window.firstResponder === stage.overview)
    }

    // MARK: The plate

    @Test("The gear is an accessibility element named Settings, and the sidebar lists it")
    func plateAccessibility() async throws {
        let rig = await rig()
        let panel = rig.stage.rail
        #expect(panel.settingsButton.isAccessibilityElement())
        #expect(panel.settingsButton.accessibilityLabel() == "Settings" && panel.settingsButton.accessibilityRole() == .button)
        let children = panel.accessibilityChildren() ?? []
        #expect(children.contains { ($0 as? NSView) === panel.settingsButton })
        #expect(panel.movesButton.isAccessibilityElement())
    }

    @Test("The plate's hover does not outlive the sidebar being hidden")
    func plateHover() async throws {
        let rig = await rig()
        let stage = rig.stage
        let plate = stage.rail.plateHover
        let inside = CGPoint(x: plate.bounds.midX, y: plate.bounds.midY)
        let event = try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: plate.convert(inside, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: rig.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        plate.mouseEntered(with: event)
        #expect(plate.isHovered)
        rig.model.toggleRail()
        stage.sync()
        #expect(!plate.isHovered)
        rig.model.toggleRail()
        stage.sync()
        #expect(!plate.isHovered && !stage.rail.plate.isHighlighted)
    }

    // MARK: Moves

    @Test("In play the foot is one line of words and one line of hint, at every sidebar width", arguments: [200, 218, 277, 320])
    func playFootIsOneLine(width: Int) async throws {
        let harness = Harness.make()
        // Marit's recorded chat would add its own line. That height is measured in WordsTests.
        harness.model.setChat(on: false)
        await harness.model.start()
        #expect(await harness.model.openGame(id: "dm1lowtm"))
        #expect(await eventually { harness.model.play != nil })
        let view = RecordView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: CGFloat(width), height: 282))
        view.layoutSubtreeIfNeeded()
        let frames = try [GameActionKind.offerDraw, .askTakeback, .resign].map { try #require(view.foot.button(for: $0)).frame }
        #expect(Set(frames.map(\.minY)).count == 1)
        #expect(frames.allSatisfy { $0.maxX <= CGFloat(width) })
        #expect(!view.foot.isCompact)
        let pad = RecordMetrics.footPad(width: CGFloat(width))
        let hint = view.foot.ink.wrappedHeight("X", role: OverlayRoles.label, width: 100)
        #expect(view.foot.frame.height == pad / 2 + RecordMetrics.buttonHeight + OverlayMetrics.labelGap + hint + pad)
    }

    @Test("The foot is never cut: at the smallest height Moves allows, Watch and a three line Review fit whole",
          arguments: [200, 218, 320])
    func footFits(width: Int) async throws {
        for build in ["watch", "review"] {
            let harness = build == "watch" ? Harness.make(signedIn: false, isDemo: false) : Harness.make(populated: false)
            let model = harness.model
            await model.start()
            await model.loadLibrary()
            if build == "watch" {
                #expect(await model.openWatch(id: "a-timed") == .opened)
            } else {
                #expect(await model.openReview(of: "df01legl") == .opened)
                await model.step(.back)
                await model.requestEvaluation()
                #expect(await eventually { model.replay?.evaluation != nil })
            }
            let view = RecordView(model: model)
            let body = MovesRule.floorHeight - MovesRule.lineHeight
            view.layOut(in: CGRect(x: 0, y: 0, width: CGFloat(width), height: body))
            let natural = view.foot.height(forWidth: CGFloat(width))
            #expect(view.foot.frame.height >= natural)
            #expect(view.list.frame.height >= RecordMetrics.rowHeight)
        }
    }
}
