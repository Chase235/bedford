import Board
import Design
import Foundation
import Game
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("Strip clocks")
struct StageClockTests {
    final class Time { var instant = ContinuousClock.now }

    private func strip(
        _ remaining: Duration, scale: ClockDisplay.Scale, time: Time = Time(), runs: Bool = false
    ) -> StripView {
        let view = StripView(frame: CGRect(x: 0, y: 0, width: 712, height: 48))
        view.now = { time.instant }
        let display = ClockDisplay(reading: ClockReading(remaining: remaining, learnedAt: time.instant), runs: runs, scale: scale)
        view.apply(StripState(side: .white, name: "Ada", title: nil, rating: 1800, taken: [], lead: 0, clock: display, isToMove: true))
        return view
    }

    nonisolated static let realTimeCases: [(Duration, String)] = [
        (Duration.seconds(754), "12:34"), (Duration.seconds(61), "1:01"), (Duration.seconds(10), "0:10"),
        (Duration.milliseconds(9_900), "9.9"), (Duration.milliseconds(300), "0.3"),
    ]
    nonisolated static let correspondenceCases: [(Duration, String)] = [
        (Duration.seconds(2 * 86_400 + 4 * 3600), "2d 4h"), (Duration.seconds(18 * 3600 + 20 * 60), "18h 20m"),
        (Duration.seconds(42 * 60), "42m"),
    ]
    nonisolated static let realLow: [(Int, Int, Bool)] = [
        (900, 61, false), (900, 59, true), (180, 23, false), (180, 22, true), (30, 7, false), (30, 5, true),
        (600, 74, false), (600, 59, true),
    ]
    nonisolated static let correspondenceLow: [(Int, Int, Bool)] = [
        (3, 9 * 3600 + 60, false), (3, 9 * 3600 - 60, true), (1, 6 * 3600 + 60, false), (1, 6 * 3600 - 60, true),
        (14, 43 * 3600, false), (14, 42 * 3600 - 60, true),
    ]

    @Test("Real time reads minutes and seconds, then tenths under ten seconds", arguments: realTimeCases)
    func realTimeText(remaining: Duration, text: String) {
        #expect(strip(remaining, scale: .realTime(initial: .seconds(900))).clockText == text)
    }

    @Test("Correspondence reads days and hours, then hours and minutes, then minutes", arguments: correspondenceCases)
    func correspondenceText(remaining: Duration, text: String) {
        #expect(strip(remaining, scale: .correspondence(period: .seconds(3 * 86_400))).clockText == text)
    }

    @Test("The low-time plate appears at each real-time threshold from spec/04", arguments: realLow)
    func realTimeThreshold(initial: Int, left: Int, low: Bool) {
        let view = strip(.seconds(left), scale: .realTime(initial: .seconds(initial)))
        #expect(view.lowPlateIsShown == low)
    }

    @Test("The plate appears at each correspondence threshold", arguments: correspondenceLow)
    func correspondenceThreshold(days: Int, left: Int, low: Bool) {
        let view = strip(.seconds(left), scale: .correspondence(period: .seconds(days * 86_400)))
        #expect(view.lowPlateIsShown == low)
    }

    @Test("The plate arrives once when a running clock crosses the threshold, and then holds still")
    func arrivesOnce() {
        let time = Time()
        let view = strip(.seconds(62), scale: .realTime(initial: .seconds(900)), time: time, runs: true)
        #expect(!view.lowPlateIsShown && view.lowArrivals == 0)
        time.instant = time.instant.advanced(by: .seconds(3))
        view.refreshClock()
        #expect(view.lowPlateIsShown && view.lowArrivals == 1)
        time.instant = time.instant.advanced(by: .seconds(5))
        view.refreshClock()
        #expect(view.lowPlateIsShown && view.lowArrivals == 1)
    }

    @Test("A clock already low when the game opens shows its plate with no arrival")
    func lowAtOpen() {
        let view = strip(.seconds(30), scale: .realTime(initial: .seconds(900)))
        #expect(view.lowPlateIsShown && view.lowArrivals == 0)
    }

    @Test("A waiting clock never asks for a tick, and a running one asks for the next change")
    func ticks() {
        #expect(strip(.seconds(100), scale: .realTime(initial: .seconds(900))).nextChange() == nil)
        let running = strip(.milliseconds(5_250), scale: .realTime(initial: .seconds(900)), runs: true)
        let wait = running.nextChange()
        #expect(wait != nil && wait! <= .milliseconds(260))
        let correspondence = strip(.seconds(30 * 3600), scale: .correspondence(period: .seconds(86_400 * 3)), runs: true)
        #expect(correspondence.nextChange()! <= .seconds(3601))
    }
}

@MainActor
@Suite("A name beside the status line's buttons")
struct StripNameBesideStatusTests {
    private func strip(name: String, width: CGFloat = 400) -> StripView {
        let view = StripView(frame: CGRect(x: 0, y: 0, width: width, height: 48))
        view.apply(StripState(side: .white, name: name, title: nil, rating: 1800, taken: [], lead: 0, clock: nil, isToMove: true))
        return view
    }

    @Test("A name that cannot be drawn whole is hidden with its rating while the status line has taken room")
    func hiddenWhenCut() {
        let view = strip(name: "A name that is far too long for what is left of the row")
        view.reservedRight = 330
        #expect(!view.showsName && !view.showsRating)
    }

    @Test("A name that fits whole shows whole, with its rating")
    func shownWhenItFits() {
        let view = strip(name: "dmitri")
        view.reservedRight = 150
        #expect(view.showsName && view.showsRating)
    }

    @Test("With no room taken a long name is cut as it always was, and the name returns when the room does")
    func unchangedWithoutRoom() {
        let view = strip(name: "A name that is far too long for what is left of the row", width: 120)
        #expect(view.showsName)
        view.reservedRight = 100
        #expect(!view.showsName)
        view.reservedRight = 0
        #expect(view.showsName)
    }

    @Test("At the smallest window, with a move placed, the name is never cut in the middle")
    func smallestWindowPlaced() async {
        let rig = await StageRig(size: CGSize(width: 840, height: 558), scale: 1, open: "dm1lowtm")
        await rig.model.place(rig.model.play!.board.position.move(san: "Qd2")!)
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        rig.stage.sync()
        let strip = rig.stage.bottomStrip
        #expect(strip.reservedRight > 0)
        let name = rig.model.play?.bottom.name ?? ""
        let available = strip.bounds.width - strip.reservedForClock - strip.reservedRight - StageMetrics.textGap
            - StripView.sideMarkSize - StageMetrics.textGap
        if !strip.showsName { #expect(Faces.width(name, TypeRoles.name) > available) }
    }
}
