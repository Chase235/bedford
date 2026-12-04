import AppKit
import Board
import Design
import Foundation
import Game
import QuartzCore
import Rules
import Testing

@testable import BedfordApp

private func luminance(_ c: SRGB) -> Double {
    func lin(_ v: UInt8) -> Double {
        let s = Double(v) / 255
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
}

private func contrast(_ a: SRGB, _ b: SRGB) -> Double {
    let (x, y) = (luminance(a), luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

@MainActor
@Suite("The evaluation bar against the field")
struct EvaluationBarContrastTests {
    @Test("The bar's edge holds 3 to 1 on the ground in both palettes, and its two tones stand apart", arguments: [Design.Appearance.graphite, .day])
    func edge(appearance: Design.Appearance) {
        let colors = appearance.colors
        #expect(contrast(EvaluationBarView.keylineColor(appearance), colors.bg) >= 3)
        #expect(contrast(colors.pieceLight, colors.pieceDark) >= 3)
    }

    @Test("The bar draws its keyline above both shares")
    func drawn() {
        let bar = EvaluationBarView(frame: CGRect(x: 0, y: 0, width: 10, height: 400))
        bar.appearanceTokens = .day
        bar.show(share: 0.5)
        let edged = bar.layer?.sublayers?.last
        #expect(edged?.borderWidth == 1)
        #expect(edged?.backgroundColor == nil)
    }
}

@MainActor
@Suite("Names and clocks keep their places")
struct StripPlaceTests {
    private func marks(_ stage: StageView) -> [CGRect] {
        let strip = stage.bottomStrip
        let texts = (strip.layer?.sublayers ?? []).filter { $0 is CATextLayer && !$0.isHidden && $0.frame.width > 0 }
        guard let name = texts.min(by: { $0.frame.minX < $1.frame.minX }),
            let clock = texts.max(by: { $0.frame.minX < $1.frame.minX })
        else { return [] }
        return [strip.frame, name.frame, clock.frame]
    }

    @Test("A game, a placed move, a refusal and a result leave the strip, the name when it shows, and the clock where they were")
    func steady() async throws {
        let rig = await StageRig(size: CGSize(width: 840, height: 640), open: "dm1lowtm")
        let stage = rig.stage
        let before = marks(stage)
        #expect(before.count == 3)
        let move = position("e4 c5").move(san: "Nf3")!
        let states: [GameSnapshot] = [
            snapshot("e4 c5", sendState: .placed, placed: move),
            snapshot("e4 c5", sendState: .refused(reason: "Lichess refused that move. A long sentence that needs a good deal of room to say what happened.")),
            snapshot("e4 c5", result: GameResult(outcome: .draw, reason: .agreement)),
        ]
        for snap in states {
            var play = try #require(rig.model.play)
            play.actions = Presenter.actions(for: snap)
            play.statusLine = Presenter.statusLine(snapshot: snap, typed: .empty, viewing: nil, reviewNotice: nil)
            stage.statusLine.apply(stage.statusContent(for: play))
            stage.placeStatusLine()
            let after = marks(stage)
            #expect(after.count == 3)
            #expect(after[0] == before[0])
            if stage.bottomStrip.showsName { #expect(after[1].minY == before[1].minY && after[1].minX == before[1].minX) }
            #expect(after[2].minY == before[2].minY && after[2].maxX == before[2].maxX)
        }
    }

    @Test("Both clocks end on the board's edge, whatever the plate does")
    func clockEdge() async {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        func clockEnd(_ strip: StripView) -> CGFloat? {
            (strip.layer?.sublayers ?? []).filter { $0 is CATextLayer && !$0.isHidden }.map(\.frame.maxX).max()
        }
        #expect(clockEnd(stage.topStrip) == stage.topStrip.bounds.width)
        #expect(clockEnd(stage.bottomStrip) == stage.bottomStrip.bounds.width)
    }
}

@MainActor
@Suite("Words that were wrong")
struct FinalWordsTests {
    @Test("A refused real-time move never tells the player to take a move back")
    func realTime() {
        let snap = snapshot("e4 e5", kind: .realTime, sendState: .refused(reason: "Lichess refused that move."))
        let line = Presenter.statusLine(snapshot: snap, typed: .empty, viewing: nil, reviewNotice: nil)
        #expect(!line.lowercased().contains("take the move back"))
        #expect(line.contains("Try another move"))
    }

    @Test("A refused correspondence move still says to take it back")
    func correspondence() {
        let move = position("e4 e5").move(san: "Nf3")!
        let snap = snapshot("e4 e5", sendState: .refused(reason: "Lichess refused that move."), placed: move)
        #expect(Presenter.statusLine(snapshot: snap, typed: .empty, viewing: nil, reviewNotice: nil).contains("Take the move back"))
    }

    @Test("Whole phrases only: entry and waiting are not next steps")
    func wholeWords() {
        #expect(Words.withNextStep("Lichess had no entry for that.", kind: .realTime).hasSuffix("Try another move."))
        #expect(Words.withNextStep("The server is waiting.", kind: .realTime).hasSuffix("Try another move."))
        #expect(Words.withNextStep("Wait a moment.", kind: .realTime) == "Wait a moment.")
    }

    @Test("A lock reason is one fixed sentence, with no bracketed fragment")
    func noFragments() {
        for why in ["no list read yet", "the last read failed", "signing in", "Lichess could not be reached", "anything else"] {
            let line = Words.refusal(.unknown(why), closing: "Watch")
            #expect(!line.contains("("))
            #expect(!line.contains(why))
            #expect(line.hasSuffix("."))
        }
    }

    @Test("Library names read forename first")
    func names() {
        #expect(Library.displayName("Kieseritzky, Lionel") == "Lionel Kieseritzky")
        #expect(Library.displayName("Carlsen,M") == "M Carlsen")
        #expect(Library.displayName("Gukesh D") == "Gukesh D")
    }
}

@MainActor
@Suite("Sign in and the lock")
struct SignInLockTests {
    @Test("Pressing Sign in leaves an open Watch alone until the grant arrives")
    func cancelledSheet() async {
        let harness = Harness.make(populated: false, signedIn: false, signIn: FakeSignIn(result: .failure(.cancelled)))
        let model = harness.model
        await model.start()
        #expect(await model.openWatch(id: "a-timed") == .opened)
        await model.signIn()
        #expect(model.surface == .watch("a-timed"))
        #expect(model.replay != nil)
    }
}

@MainActor
@Suite("The rail and the finished game")
struct FinalRailTests {
    @Test("Signed out, the rail carries Sign in as well as the main area")
    func railSignIn() async {
        let harness = Harness.make(signedIn: false)
        await harness.model.start()
        let message = RailBuilder.message(harness.model, overview: false)
        #expect(message?.actions.map(\.action) == [.signIn])
    }

    @Test("An ended game offers Review in the record foot, and says why when it is closed")
    func reviewButton() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.model.perform(.resign)
        #expect(await eventually { rig.model.play?.result != nil })
        let play = try #require(rig.model.play)
        #expect(play.actions.contains { $0.kind == .review })
        let plan = RecordFootPlan.make(surface: rig.model.surface, play: play, replay: nil)
        #expect(plan.actions.map(\.kind).contains(.review))
    }
}
