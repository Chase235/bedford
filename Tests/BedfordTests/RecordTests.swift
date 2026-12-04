import AppKit
import Design
import Foundation
import Game
import Review
import Rules
import Testing

@testable import BedfordApp

private func rows(moves count: Int) -> [MoveRow] {
    var out: [MoveRow] = []
    for ply in 1...max(count, 1) where ply <= count {
        let number = (ply + 1) / 2
        if ply % 2 == 1 {
            out.append(MoveRow(number: number, white: "w\(ply)", black: nil, whitePly: ply, blackPly: nil))
        } else {
            out[out.count - 1].black = "b\(ply)"
            out[out.count - 1].blackPly = ply
        }
    }
    return out
}

@Suite("The move list's layout")
struct MoveListLayoutTests {
    private let width: CGFloat = 220

    @Test("One move is one row with one cell, and its band sits on that cell", arguments: [0, 1])
    func oneMove(current: Int) {
        let layout = MoveListLayout(rows: rows(moves: 1), width: width, currentPly: current)
        #expect(layout.rows.count == 1)
        #expect(layout.cells.count == 1)
        #expect(layout.contentHeight == RecordMetrics.rowHeight)
        #expect(layout.cells[0].rect == layout.whiteRect(0))
        if current == 1 {
            #expect(layout.band == layout.whiteRect(0).insetBy(dx: RecordMetrics.bandInset, dy: RecordMetrics.bandInset))
        } else {
            #expect(layout.band == nil)
        }
    }

    @Test("Two moves fill one row in two columns, white then black, and the band follows the current move")
    func twoMoves() {
        let one = MoveListLayout(rows: rows(moves: 2), width: width, currentPly: 1)
        let two = MoveListLayout(rows: rows(moves: 2), width: width, currentPly: 2)
        #expect(one.rows.count == 1)
        #expect(one.cells.map(\.ply) == [1, 2])
        #expect(one.whiteRect(0).maxX == one.blackRect(0).minX)
        #expect(one.blackRect(0).maxX <= width - RecordMetrics.listInset)
        #expect(one.band?.minX == one.whiteRect(0).minX + RecordMetrics.bandInset)
        #expect(two.band?.minX == two.blackRect(0).minX + RecordMetrics.bandInset)
    }

    @Test("Sixty moves are thirty rows, and a click lands on the move under the pointer")
    func sixtyMoves() {
        let layout = MoveListLayout(rows: rows(moves: 60), width: width, currentPly: 60)
        #expect(layout.rows.count == 30)
        #expect(layout.contentHeight == 30 * RecordMetrics.rowHeight)
        #expect(layout.cells.count == 60)
        let white = layout.whiteRect(9)
        let black = layout.blackRect(9)
        #expect(layout.ply(at: CGPoint(x: white.midX, y: white.midY)) == 19)
        #expect(layout.ply(at: CGPoint(x: black.midX, y: black.midY)) == 20)
        #expect(layout.ply(at: CGPoint(x: 2, y: white.midY)) == nil)
        #expect(layout.ply(at: CGPoint(x: white.midX, y: layout.contentHeight + 5)) == nil)
    }

    @Test("Two hundred moves scroll, and the current move is always in view")
    func twoHundredMoves() {
        let viewport: CGFloat = 300
        let height = RecordMetrics.rowHeight
        let all = rows(moves: 200)
        #expect(all.count == 100)
        for ply in [0, 1, 2, 37, 100, 163, 199, 200] {
            let layout = MoveListLayout(rows: all, width: width, currentPly: ply)
            #expect(layout.contentHeight == 100 * height)
            let offset = layout.scrollOffset(from: 0, viewport: viewport)
            #expect(offset >= 0 && offset <= layout.contentHeight - viewport)
            if let index = layout.rowIndex(ofPly: ply), ply > 0 {
                let top = CGFloat(index) * height
                #expect(top >= offset && top + height <= offset + viewport, "ply \(ply)")
            }
        }
        let live = MoveListLayout(rows: all, width: width, currentPly: 200)
        #expect(live.scrollOffset(from: 0, viewport: viewport) == live.contentHeight - viewport)
        let start = MoveListLayout(rows: all, width: width, currentPly: 0)
        #expect(start.scrollOffset(from: 500, viewport: viewport) == 0)
    }

    @Test("A move already in view does not move the list")
    func steady() {
        let layout = MoveListLayout(rows: rows(moves: 200), width: width, currentPly: 41)
        #expect(layout.scrollOffset(from: 400, viewport: 300) == 400)
    }

    @Test("With White's move first among beta moves the label sits above its row and nothing else moves")
    func labelAboveWhite() {
        let layout = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 0, triedFromPly: 5)
        #expect(layout.lines.count == 4)
        #expect(layout.labelIndex == 2)
        #expect(layout.row(1)?.number == 2)
        #expect(layout.row(3)?.whitePly == 5)
        #expect(layout.rowIndex(ofPly: 4) == 1)
        #expect(layout.rowIndex(ofPly: 5) == 3)
        #expect(layout.labelRect(2).height == RecordMetrics.rowHeight)
        #expect(layout.labelRect(2).minX == layout.numberRect(2).minX)
        #expect(layout.cells.map(\.rect.minY) == [0, 0, 1, 1, 3, 3].map { CGFloat($0) * RecordMetrics.rowHeight })
    }

    @Test("With Black's move first among beta moves the row splits around the label")
    func labelSplitsRow() {
        let layout = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 0, triedFromPly: 4)
        #expect(layout.lines.count == 5)
        #expect(layout.labelIndex == 2)
        let real = layout.row(1)
        #expect(real?.white == "w3" && real?.black == nil && real?.blackPly == nil)
        let beta = layout.row(3)
        #expect(beta?.number == 2 && beta?.white == nil && beta?.whitePly == nil)
        #expect(beta?.black == "b4" && beta?.blackPly == 4)
        #expect(layout.rowIndex(ofPly: 3) == 1)
        #expect(layout.rowIndex(ofPly: 4) == 3)
        #expect(layout.row(4)?.whitePly == 5)
    }

    @Test("No beta moves, no label")
    func noLabel() {
        let layout = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 0)
        #expect(layout.labelIndex == nil)
        #expect(layout.lines.count == 3)
    }

    @Test("A click above the label, on it and below it")
    func clicksAroundLabel() {
        let layout = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 0, triedFromPly: 5)
        func hit(_ rect: CGRect) -> Int? { layout.ply(at: CGPoint(x: rect.midX, y: rect.midY)) }
        #expect(hit(layout.blackRect(1)) == 4)
        #expect(hit(layout.whiteRect(2)) == nil)
        #expect(hit(layout.blackRect(2)) == nil)
        #expect(hit(layout.numberRect(2)) == nil)
        #expect(hit(layout.whiteRect(3)) == 5)
        #expect(hit(layout.blackRect(3)) == 6)
        let split = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 0, triedFromPly: 4)
        #expect(split.ply(at: CGPoint(x: split.whiteRect(3).midX, y: split.whiteRect(3).midY)) == nil)
        #expect(split.ply(at: CGPoint(x: split.blackRect(1).midX, y: split.blackRect(1).midY)) == nil)
        #expect(split.ply(at: CGPoint(x: split.blackRect(3).midX, y: split.blackRect(3).midY)) == 4)
    }

    @Test("The band follows a beta move below the label, and the list is one row taller")
    func bandOnBeta() {
        let layout = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 5, triedFromPly: 5)
        #expect(layout.band == layout.whiteRect(3).insetBy(dx: RecordMetrics.bandInset, dy: RecordMetrics.bandInset))
        #expect(layout.contentHeight == 4 * RecordMetrics.rowHeight)
        let split = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 4, triedFromPly: 4)
        #expect(split.band == split.blackRect(3).insetBy(dx: RecordMetrics.bandInset, dy: RecordMetrics.bandInset))
        #expect(split.contentHeight == 5 * RecordMetrics.rowHeight)
    }

    @Test("At the last beta move the list rests at the bottom, label included")
    func scrollAtLastBeta() {
        let all = rows(moves: 200)
        let layout = MoveListLayout(rows: all, width: width, currentPly: 200, triedFromPly: 199)
        #expect(layout.contentHeight == 101 * RecordMetrics.rowHeight)
        #expect(layout.scrollOffset(from: 0, viewport: 300) == layout.contentHeight - 300)
        let middle = MoveListLayout(rows: all, width: width, currentPly: 199, triedFromPly: 199)
        let offset = middle.scrollOffset(from: 0, viewport: 300)
        let top = CGFloat(middle.rowIndex(ofPly: 199) ?? 0) * RecordMetrics.rowHeight
        #expect(top >= offset && top + RecordMetrics.rowHeight <= offset + 300)
    }

    @Test("The drawing range counts the label row")
    func visibleRange() {
        let layout = MoveListLayout(rows: rows(moves: 6), width: width, currentPly: 0, triedFromPly: 5)
        #expect(layout.visibleRange(minY: 0, maxY: layout.contentHeight + 50) == 0...3)
        #expect(layout.visibleRange(minY: 2 * RecordMetrics.rowHeight + 1, maxY: 2 * RecordMetrics.rowHeight + 2) == 2...2)
    }

    @Test("The band is never drawn in the accent")
    @MainActor
    func bandIsNeutral() async throws {
        let harness = Harness.make()
        await harness.model.start()
        #expect(await harness.model.openGame(id: "dm1lowtm"))
        #expect(await eventually { harness.model.play != nil })
        let view = RecordView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 260, height: 520))
        let band = try #require(view.list.geometry.band)
        #expect(band.height < RecordMetrics.rowHeight)
        #expect(view.list.geometry.currentPly == harness.model.play?.ply)
    }
}

@MainActor
@Suite("The foot of the record")
struct RecordFootTests {
    @Test("In play the foot is Draw, Take back and Resign, and Resign takes the hold")
    func play() async throws {
        let harness = Harness.make()
        await harness.model.start()
        #expect(await harness.model.openGame(id: "dm1lowtm"))
        #expect(await eventually { harness.model.play != nil })
        let view = RecordView(model: harness.model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 260, height: 520))
        #expect(view.mode == .play)
        #expect(view.foot.actionTitles == ["Draw", "Takeback", "Resign"])
        #expect(view.foot.button(for: .offerDraw)?.accessibilityLabel() == "Offer draw")
        #expect(view.foot.button(for: .askTakeback)?.accessibilityLabel() == "Ask for takeback")
        #expect(view.foot.plan.holdHint == "Hold Resign for one second.")
        let resign = try #require(view.foot.button(for: .resign))
        #expect(resign.hold == Motion.hold)
        #expect(view.foot.button(for: .offerDraw)?.hold == nil)
        #expect(view.foot.evaluateButton.isHidden)
        #expect(view.foot.transportButton.isHidden)
    }

    @Test("Resign reads Abort while the game can be aborted")
    func abort() async throws {
        let harness = Harness.make()
        await harness.model.start()
        #expect(await harness.model.openLocalGame(side: .white))
        #expect(await eventually { harness.model.play != nil })
        let actions = harness.model.play?.actions ?? []
        let plan = RecordFootPlan.make(surface: harness.model.surface, play: harness.model.play, replay: nil)
        #expect(plan.actions == actions)
        let titles = actions.map(\.title)
        if harness.model.play?.isAbortable == true {
            #expect(titles.contains("Abort") && !titles.contains("Resign"))
        } else {
            #expect(titles.contains("Resign") && !titles.contains("Abort"))
        }
    }

    @Test("In review the foot is Evaluate alone, and nothing about the engine shows until it is asked")
    func review() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.step(.back)
        let view = RecordView(model: model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 260, height: 520))
        #expect(view.mode == .review)
        #expect(view.foot.actionTitles.isEmpty)
        #expect(view.foot.evaluateButton.title == "Evaluate")
        #expect(!view.foot.evaluateButton.isHidden)
        let before = try #require(view.foot.plan.evaluating)
        #expect(before.reading == nil && before.source == nil && before.lines.isEmpty && before.note == nil)

        await model.requestEvaluation()
        #expect(await eventually { model.replay?.evaluation != nil })
        view.refresh()
        let after = try #require(view.foot.plan.evaluating)
        #expect(after.buttonTitle == "Stop")
        #expect(after.reading != nil)
        #expect(after.source?.hasSuffix("depth \(model.replay?.evaluation?.depth ?? -1)") == true)
        #expect(after.lines.count <= 3)
    }

    @Test("An engine line never moves a piece")
    func linesDoNotMove() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.step(.back)
        let before = try #require(model.replay?.board.position)
        let plyBefore = model.replay?.ply
        await model.requestEvaluation()
        #expect(await eventually { model.replay?.evaluation != nil })
        let view = RecordView(model: model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 260, height: 520))
        #expect(model.replay?.board.position == before)
        #expect(model.replay?.ply == plyBefore)
        let lines = view.foot.plan.evaluating?.lines ?? []
        #expect(!lines.isEmpty)
        for line in lines { #expect(!line.contains("\u{2014}") && !line.contains("\u{2192}")) }
    }

    @Test("In Watch the foot is the transport, the slider, the kind of game and the key hint")
    func watch() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        let model = harness.model
        await model.start()
        await model.loadLibrary()
        #expect(await model.openWatch(id: "a-timed") == .opened)
        let view = RecordView(model: model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 260, height: 520))
        #expect(view.mode == .watch)
        #expect(view.foot.actionTitles.isEmpty)
        #expect(view.foot.transportButton.title == "Play")
        #expect(!view.foot.slider.isHidden)
        #expect(view.foot.plan.transport?.kindLine == "Clock times from the broadcast")
        #expect(RecordFootPlan.watchHint == "Space plays. Arrows step.")
        await model.watchPlayPause()
        view.refresh()
        #expect(view.foot.transportButton.title == "Pause")
    }

    @Test("The transport's scale follows the game: nine stops with clocks, six beats without")
    func scales() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        let model = harness.model
        await model.start()
        await model.loadLibrary()
        let view = RecordView(model: model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 260, height: 520))

        #expect(await model.openWatch(id: "a-timed") == .opened)
        view.refresh()
        #expect(view.foot.slider.stops == PaceScale.multiplierStops.count)
        #expect(view.foot.plan.transport?.hasClocks == true)
        view.foot.slider.step(-8)
        #expect(await eventually { model.replay?.watch?.speedLabel == "Real time" })
        view.foot.slider.step(8)
        #expect(await eventually { model.replay?.watch?.speedLabel == "256 times real time" })

        #expect(await model.openWatch(id: "b-plain") == .opened)
        view.refresh()
        #expect(view.foot.slider.stops == PaceScale.beatStops.count)
        #expect(view.foot.plan.transport?.kindLine == "No move times were recorded")
        view.foot.slider.step(-5)
        #expect(await eventually { model.replay?.watch?.speedLabel == "One move every 8 seconds" })
        view.foot.slider.step(5)
        #expect(await eventually { model.replay?.watch?.speedLabel == "4 moves a second" })
    }

    @Test("The slider is a slider to VoiceOver, with its value in words")
    func sliderAccessibility() async throws {
        let slider = SpeedSlider(stops: 9, position: 0.5, valueWords: "16 times real time")
        #expect(slider.accessibilityRole() == .slider)
        #expect(slider.accessibilityLabel() == "Speed")
        #expect(slider.accessibilityValueDescription() == "16 times real time")
        #expect(slider.accessibilityMinValue() as? Int == 0 || slider.accessibilityMinValue() as? Double == 0)
        #expect(slider.accessibilityValue() as? NSNumber == 0.5)
        var seen: [Double] = []
        slider.onChange = { seen.append($0) }
        #expect(slider.accessibilityPerformIncrement())
        #expect(slider.accessibilityPerformDecrement())
        #expect(seen == [0.625, 0.5])
    }

    @Test("A click on a move steps the game there")
    func clickSteps() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        let view = RecordView(model: model)
        view.layOut(in: CGRect(x: 0, y: 0, width: 260, height: 520))
        view.step(toPly: 4)
        #expect(await eventually { model.replay?.ply == 4 })
        view.step(toPly: 9)
        #expect(await eventually { model.replay?.ply == 9 })
        view.step(toPly: 0)
        #expect(await eventually { model.replay?.ply == 0 })
        view.step(toPly: 13)
        #expect(await eventually { model.replay?.ply == 13 })
    }

    @Test("A hold runs its action only after the hold, and an early release runs nothing")
    func holds() async throws {
        let button = OverlayButton(title: "Resign", style: .word, hold: 0.05)
        var fired = 0
        button.onPress = { fired += 1 }
        button.beginHold()
        button.endHold(fired: false)
        try await Task.sleep(for: .milliseconds(120))
        #expect(fired == 0)
        button.beginHold()
        #expect(button.isHolding)
        #expect(await eventually { fired == 1 })
        #expect(!button.isHolding)
    }
}

@Suite("The evaluation band's words")
struct EvaluationWordsTests {
    @Test("The thresholds are named, and the words change on them")
    func thresholds() {
        let even = EvaluationThresholds.evenBelow
        let winning = EvaluationThresholds.winningFrom
        #expect(even == 50 && winning == 300)
        #expect(EvaluationReading.make(.centipawns(0)).word == "Even")
        #expect(EvaluationReading.make(.centipawns(even - 1)).word == "Even")
        #expect(EvaluationReading.make(.centipawns(even)).word == "White is better")
        #expect(EvaluationReading.make(.centipawns(winning - 1)).word == "White is better")
        #expect(EvaluationReading.make(.centipawns(winning)).word == "White is winning")
        #expect(EvaluationReading.make(.centipawns(-(even - 1))).word == "Even")
        #expect(EvaluationReading.make(.centipawns(-even)).word == "Black is better")
        #expect(EvaluationReading.make(.centipawns(-(winning - 1))).word == "Black is better")
        #expect(EvaluationReading.make(.centipawns(-winning)).word == "Black is winning")
    }

    @Test("The number follows the word, and a mate is a win in moves")
    func numbers() {
        #expect(EvaluationReading.make(.centipawns(82)).line == "White is better, +0.82")
        #expect(EvaluationReading.make(.centipawns(-415)).line == "Black is winning, -4.15")
        #expect(EvaluationReading.make(.centipawns(0)).line == "Even, 0.00")
        #expect(EvaluationReading.make(.mate(3)).line == "White is winning, M3")
        #expect(EvaluationReading.make(.mate(-2)).line == "Black is winning, -M2")
        #expect(EvaluationReading.make(.centipawns(-415)).spoken == "Black is winning, minus 4.15")
    }

    @Test("The bar gives White more as the score rises, and a mate fills it")
    func share() {
        let shares = [-800, -300, -50, 0, 50, 300, 800].map { EvaluationReading.make(.centipawns($0)).whiteShare }
        #expect(shares == shares.sorted())
        #expect(abs(EvaluationReading.make(.centipawns(0)).whiteShare - 0.5) < 1e-9)
        #expect(abs(EvaluationReading.make(.centipawns(300)).whiteShare - 0.75) < 0.01)
        #expect(EvaluationReading.make(.mate(4)).whiteShare == 1)
        #expect(EvaluationReading.make(.mate(-4)).whiteShare == 0)
    }

    @Test("Source and depth read in mono words, and lines are numbered moves from the position")
    func sourceAndLines() throws {
        let position = Rules.Position.start
        let e4 = try #require(position.move(san: "e4"))
        let after = try #require(position.applying(e4))
        let e5 = try #require(after.move(san: "e5"))
        let evaluation = Evaluation(
            score: .centipawns(30), depth: 41,
            lines: [EvaluationLine(moves: [e4, e5], score: .centipawns(30))], source: .cloud)
        #expect(EvaluationReading.sourceLine(evaluation) == "Lichess cloud, depth 41")
        #expect(EvaluationReading.lines(evaluation, from: position) == ["1. e4 e5"])
        let engine = Evaluation(score: .centipawns(0), depth: 18, lines: [], source: .engine)
        #expect(EvaluationReading.sourceLine(engine) == "Engine on this Mac, depth 18")
    }
}
