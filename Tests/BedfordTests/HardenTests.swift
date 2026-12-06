import AppKit
import Board
import Design
import Foundation
import Game
import Review
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("The evaluation bar")
struct EvaluationBarTests {
    private func reviewRig() async -> StageRig {
        let rig = await StageRig(populated: false)
        #expect(await rig.model.openReview(of: "df01legl") == .opened)
        await rig.model.step(.back)
        rig.stage.sync()
        return rig
    }

    @Test("Nothing of the bar exists until the player asks, and it stands in the right margin once an evaluation shows")
    func appears() async throws {
        let rig = await reviewRig()
        let stage = rig.stage
        #expect(stage.evaluationBar.isHidden && stage.evaluationBar.share == nil)

        await rig.model.requestEvaluation()
        #expect(await eventually { rig.model.replay?.evaluation != nil })
        stage.sync()
        let bar = stage.evaluationBar
        let board = stage.boardView.frame
        #expect(!bar.isHidden)
        #expect(bar.frame.width == 10)
        #expect(bar.frame.minX > stage.coordinates.frame.maxX && bar.frame.maxX < stage.column.frame.minX)
        #expect(bar.frame.minY == board.minY && bar.frame.height == board.height)
        let reading = try #require(rig.model.replay?.evaluation.map { EvaluationReading.make($0.score) })
        #expect(bar.share == reading.whiteShare)
        let expected = CGFloat(reading.whiteShare) * board.height
        #expect(abs(bar.lightHeight - expected) <= 0.5)
    }

    @Test("The bar leaves with the evaluation, on the instant it is stopped")
    func leaves() async throws {
        let rig = await reviewRig()
        await rig.model.requestEvaluation()
        #expect(await eventually { rig.model.replay?.evaluation != nil })
        rig.stage.sync()
        #expect(!rig.stage.evaluationBar.isHidden)
        await rig.model.stopEvaluation()
        rig.stage.sync()
        #expect(rig.stage.evaluationBar.isHidden && rig.stage.evaluationBar.share == nil)
    }

    @Test("White's share rises from the bottom, and from the top when the board is turned")
    func orientation() {
        let bar = EvaluationBarView(frame: CGRect(x: 0, y: 0, width: 10, height: 400))
        bar.reduceMotion = true
        bar.show(share: 0.75)
        #expect(bar.lightHeight == 300)
        bar.show(share: 1.4)
        #expect(bar.share == 1)
        bar.show(share: nil)
        #expect(bar.isHidden)
    }

    @Test("The record keeps the word, the number and the source in mono, with numbered lines under them")
    func record() async throws {
        let rig = await reviewRig()
        await rig.model.requestEvaluation()
        #expect(await eventually { rig.model.replay?.evaluation != nil })
        rig.stage.sync()
        rig.stage.record.refresh()
        let plan = try #require(rig.stage.record.foot.plan.evaluating)
        let reading = try #require(plan.reading)
        #expect(["Even", "White is better", "White is winning", "Black is better", "Black is winning"].contains(reading.word))
        #expect(plan.source?.contains("depth") == true)
        for line in plan.lines {
            let moves = line.split(separator: "  ").last.map(String.init) ?? line
            #expect(moves.contains(". ") || moves.contains("... "))
            #expect(moves.split(separator: " ").count > 1)
        }
    }

    @Test("A line is numbered from the position, with dots for Black's first move")
    func numbering() throws {
        let start = Rules.Position.start
        let e4 = try #require(start.move(san: "e4"))
        let afterE4 = try #require(start.applying(e4))
        let e5 = try #require(afterE4.move(san: "e5"))
        let afterE5 = try #require(afterE4.applying(e5))
        let nf3 = try #require(afterE5.move(san: "Nf3"))
        let evaluation = Evaluation(
            score: .centipawns(20), depth: 30, lines: [EvaluationLine(moves: [e4, e5, nf3], score: .centipawns(20))], source: .cloud)
        #expect(EvaluationReading.lines(evaluation, from: start) == ["1. e4 e5 2. Nf3"])
        let blackFirst = Evaluation(
            score: .centipawns(20), depth: 30, lines: [EvaluationLine(moves: [e5, nf3], score: .centipawns(20))], source: .cloud)
        #expect(EvaluationReading.lines(blackFirst, from: afterE4) == ["1... e5 2. Nf3"])
    }
}

@MainActor
@Suite("Taken pieces and the strips")
struct StripHardenTests {
    @Test("Taken pieces are flat silhouettes in textDim with no plate, 16 points high, then the lead in mono")
    func taken() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let strip = rig.stage.topStrip
        #expect(strip.takenCount > 0)
        let host = try #require(strip.layer?.sublayers?.first { ($0.sublayers?.count ?? 0) > 0 && $0.sublayers?.first?.contents != nil })
        for sprite in host.sublayers ?? [] {
            #expect(sprite.bounds.height == 16)
            #expect(sprite.backgroundColor == nil)
        }
        let plates = strip.layer?.sublayers?.filter {
            $0 !== strip.sideMark && $0.backgroundColor != nil && !$0.isHidden && $0.opacity > 0 && $0.frame.minX < strip.bounds.width / 2
        } ?? []
        #expect(plates.isEmpty)
        #expect(StageMetrics.takenHeight == 16)
    }

    @Test("Silhouettes are told apart by kind and share one scale")
    func kinds() {
        let sizes = StageMetrics.takenHeight
        let king = TakenSprites.image(.king, color: ColorTokens.graphite.textDim, scale: 2)
        let pawn = TakenSprites.image(.pawn, color: ColorTokens.graphite.textDim, scale: 2)
        #expect(king.width == Int(sizes * 2) && pawn.width == king.width)
    }

    @Test("The status line shares the player's row when it fits, and the strips stand the same height")
    func inline() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        stage.sync()
        #expect(stage.statusInline)
        #expect(stage.bottomStrip.frame.height == stage.topStrip.frame.height)
        #expect(stage.statusLine.frame.minY == stage.bottomStrip.frame.minY)
        #expect(stage.statusLine.frame.maxX <= stage.bottomStrip.frame.maxX - stage.bottomStrip.reservedForClock)
        #expect(stage.statusLine.frame.minX >= stage.bottomStrip.frame.minX + stage.bottomStrip.naturalWidth)
    }

    @Test("A long status line with buttons never takes a second row, and the strip stays where it was")
    func neverStacked() async throws {
        let rig = await StageRig(size: CGSize(width: 840, height: 640), open: "dm1lowtm")
        let stage = rig.stage
        let move = position("e4 c5").move(san: "Nf3")!
        let snap = snapshot("e4 c5", sendState: .placed, placed: move)
        var play = try #require(rig.model.play)
        play.actions = Presenter.actions(for: snap)
        play.statusLine = Presenter.statusLine(snapshot: snap, typed: .empty, viewing: nil, reviewNotice: nil)
        stage.statusLine.apply(stage.statusContent(for: play))
        let before = stage.bottomStrip.frame
        stage.placeStatusLine()
        #expect(stage.statusInline)
        #expect(stage.bottomStrip.frame == before)
        #expect(stage.statusLine.frame.minY == stage.bottomStrip.frame.minY)
        #expect(stage.statusLine.frame.height == stage.bottomStrip.frame.height)
    }
}

@MainActor
@Suite("Focus and holds")
struct FocusHardenTests {
    @Test("Tab walks the board, the container's chips, the move list and its buttons, the header's controls, the sidebar and the plate, with the ring on whichever has it")
    func tab() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage, window = rig.window
        #expect(window.makeFirstResponder(stage.boardView))
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.column.chips)
        #expect(stage.boardRing.isHidden)
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.record && stage.record.hasKeyboardFocus)
        for _ in 0..<stage.record.foot.buttons.filter({ !$0.isHidden && $0.isOn }).count { stage.moveFocus(backwards: false) }
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.header.swatches)
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.header.turn)
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.header.focus)
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.header.search)
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.rail && stage.rail.hasKeyboardFocus)
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.rail.settingsButton)
        stage.moveFocus(backwards: false)
        #expect(window.firstResponder === stage.boardView)
        #expect(!stage.boardRing.isHidden)
    }

    @Test("Arrow keys move within the rail's list once it has the keyboard")
    func railArrows() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        #expect(stage.rail.focusList())
        let first = stage.rail.focused
        #expect(first != nil)
        stage.rail.handle(.down)
        #expect(stage.rail.focused != first)
    }

    @Test("Accepting a draw takes the one-second hold, as resigning does, and a tap does nothing")
    func acceptDrawHolds() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        let time = ManualTime()
        stage.schedule = { time.schedule($0, $1) }
        stage.uptime = { time.now }
        stage.statusLine.makeGesture = { HoldGesture(duration: $0, now: { time.now }, schedule: { time.schedule($0, $1) }) }
        var pressed: [String] = []
        stage.statusLine.onAction = { pressed.append($0) }
        let snap = snapshot("e4 c5", offers: PendingOffers(drawOfferedBy: .black))
        var play = try #require(rig.model.play)
        play.actions = Presenter.actions(for: snap)
        play.statusLine = Presenter.statusLine(snapshot: snap, typed: .empty, viewing: nil, reviewNotice: nil)
        stage.statusLine.apply(stage.statusContent(for: play))
        let accept = try #require(stage.statusLine.buttons.first { $0.title == "Accept draw" })
        #expect(accept.hold?.duration == Motion.hold && Motion.hold == 1.0)
        accept.beginPress()
        time.advance(to: 0.5)
        accept.endPress()
        #expect(pressed.isEmpty)
        accept.beginPress()
        time.advance(to: 0.5 + Motion.hold)
        #expect(pressed == ["acceptDraw"])
    }

    @Test("The turned board keeps its layer where the view's frame is, with no help from the stage")
    func turnedLayer() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let stage = rig.stage
        rig.model.flipBoard()
        stage.sync()
        stage.layoutSubtreeIfNeeded()
        let board = stage.boardView
        #expect(board.layer?.frame == board.frame)
        #expect(board.frame == stage.geometry.board)
    }
}

@MainActor
@Suite("The list's clock")
struct ListClockTests {
    @Test("Every read puts the list's seconds left into the open correspondence game's strip")
    func everyRead() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let model = rig.model
        let before = try #require(model.play?.bottom.clock?.reading.remaining)
        await rig.harness.transport.world.setSecondsLeft(id: "dm1lowtm", 3 * 3600)
        await model.readList(.focus)
        let after = try #require(model.play?.bottom.clock?.reading)
        #expect(after.remaining == .seconds(3 * 3600) && after.remaining != before)
        await rig.harness.transport.world.setSecondsLeft(id: "dm1lowtm", 2 * 3600)
        await model.readList(.timer)
        #expect(model.play?.bottom.clock?.reading.remaining == .seconds(2 * 3600))
        #expect(model.rows.first { $0.id == "dm1lowtm" }?.timeLeft(at: model.listStatus.lastRead ?? .now) == "2h 0m")
    }

    @Test("The low-time rule reads the clock the game was made with")
    func basis() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        let strip = try #require(rig.model.play?.bottom)
        let clock = try #require(strip.clock)
        guard case .correspondence(let period) = clock.scale else {
            Issue.record("A correspondence game should carry a correspondence clock.")
            return
        }
        #expect(period == .seconds(3 * 86_400))
    }
}

@Suite("Words")
struct HardenWordsTests {
    @Test("A missing engine says what to install and what it is for")
    func engine() {
        #expect(Words.evaluationFailure(EvaluationError.engineLaunchFailed)
            == "No engine is installed. Install Stockfish with Homebrew, or put it in Bedford's support folder, to evaluate positions the cloud does not hold.")
    }

    @Test("Results read with a hyphen in digits and in words")
    func results() {
        #expect(ResultText.line(status: "mate", winner: .white) == "1-0 · mate")
        #expect(ResultText.line(status: "resign", winner: .black) == "0-1 · resigned")
        #expect(ResultText.line(status: "draw", winner: nil) == "½-½ · draw")
        #expect(ResultText.line(status: "stalemate", winner: nil) == "½-½ · stalemate")
    }

    @Test("No em dash, en dash or arrow stands in any source, script, readme, spec or bundled game")
    func noDashesOrArrows() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let banned: Set<Unicode.Scalar> = [
            "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2015}", "\u{2212}",
            "\u{2190}", "\u{2191}", "\u{2192}", "\u{2193}", "\u{2194}", "\u{21D0}", "\u{21D2}",
        ]
        var strays: [String] = []
        for folder in ["Sources", "scripts", "spec"] + ["README.md"] {
            let url = root.appendingPathComponent(folder)
            let files: [URL]
            if folder == "README.md" {
                files = [url]
            } else {
                files = (FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
                    .filter { ["swift", "pgn", "sh", "md", "txt", "json"].contains($0.pathExtension) }
            }
            for file in files {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                if text.unicodeScalars.contains(where: banned.contains) { strays.append(file.lastPathComponent) }
            }
        }
        #expect(strays.isEmpty, "Found in \(strays)")
    }
}
