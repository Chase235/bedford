import Foundation
import Testing

@testable import Journeys

struct ReviewQueueTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let day = 86400.0

    @Test func climbsTheLadderOnGood() {
        var q = ReviewQueue()
        q.add(id: "a", journey: "forks", theme: "fork", now: start)
        #expect(q.items["a"]!.due == start + 4 * 3600)
        q.grade("a", .good, now: start + day)
        #expect(q.items["a"]!.level == 1 && q.items["a"]!.due == start + 2 * day)
        q.grade("a", .hard, now: start + 2 * day)
        #expect(q.items["a"]!.level == 1 && q.items["a"]!.due == start + 3 * day)
        q.grade("a", .again, now: start + 3 * day)
        #expect(q.items["a"]!.level == 0)
    }

    @Test func lateReviewKeepsItsRung() {
        var q = ReviewQueue()
        q.add(id: "a", journey: "forks", theme: "fork", now: start)
        q.grade("a", .good, now: start + day)
        q.grade("a", .good, now: start + 40 * day)
        #expect(q.items["a"]!.level == 2)
    }

    @Test func topRungHolds() {
        var q = ReviewQueue()
        q.add(id: "a", journey: "forks", theme: "fork", now: start)
        for i in 1...20 { q.grade("a", .good, now: start + Double(i) * 200 * day) }
        #expect(q.items["a"]!.level == Ladder.intervals.count - 1)
        #expect(q.isKept(journey: "forks"))
    }

    @Test func capLimitsTodayAndJourneysTakeTurns() {
        var q = ReviewQueue()
        for i in 0..<12 { q.add(id: "f\(i)", journey: "forks", theme: "fork", now: start + Double(i)) }
        for i in 0..<3 { q.add(id: "r\(i)", journey: "rooks", theme: "rookEndgame", now: start + 100 + Double(i)) }
        let now = start + day
        let cap = DailyCap(minutes: 10)
        #expect(cap.items == 10)
        let today = q.today(now: now, cap: cap, doneToday: 0)
        #expect(today.count == 10)
        #expect(today.map(\.id) == (0..<10).map { "f\($0)" })
        #expect(q.today(now: now, cap: cap, doneToday: 7).count == 3)
        #expect(q.newRoom(now: now, cap: cap, doneToday: 0) == 0)
    }

    @Test func journeysAlternateWhenBothAreDue() {
        var q = ReviewQueue()
        for i in 0..<3 { q.add(id: "f\(i)", journey: "forks", theme: "fork", now: start + Double(i)) }
        for i in 0..<3 { q.add(id: "m\(i)", journey: "mates", theme: "mateIn2", now: start + 10 + Double(i)) }
        let today = q.today(now: start + day, cap: DailyCap(), doneToday: 0)
        #expect(today.map(\.journey) == ["forks", "mates", "forks", "mates", "forks", "mates"])
    }

    @Test func confusablePairsSitTogether() {
        var q = ReviewQueue()
        q.add(id: "p", journey: "a", theme: "pin", now: start)
        q.add(id: "x", journey: "a", theme: "fork", now: start + 1)
        q.add(id: "s", journey: "a", theme: "skewer", now: start + 2)
        #expect(q.today(now: start + day, cap: DailyCap(), doneToday: 0).map(\.id) == ["p", "s", "x"])
    }

    @Test func backlogBrakesNewSteps() {
        var q = ReviewQueue()
        let cap = DailyCap(minutes: 10)
        for i in 0...cap.items { q.add(id: "f\(i)", journey: "forks", theme: "fork", now: start) }
        q.add(id: "r0", journey: "rooks", theme: "rookEndgame", now: start)
        let now = start + day
        #expect(!q.mayOpenNewStep(journey: "forks", now: now, cap: cap))
        #expect(q.mayOpenNewStep(journey: "rooks", now: now, cap: cap))
        #expect(q.newStepOrder(active: ["forks", "rooks", "mates"], after: "rooks", now: now, cap: cap) == ["mates", "rooks"])
    }

    @Test func survivesSaving() throws {
        var q = ReviewQueue()
        q.add(id: "a", journey: "forks", theme: "fork", now: start)
        #expect(try JSONDecoder().decode(ReviewQueue.self, from: JSONEncoder().encode(q)) == q)
    }
}
