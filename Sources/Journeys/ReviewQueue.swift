import Foundation

/// What a review taught us. Puzzles carry no timer, so there is no Easy.
public enum Grade: String, Sendable, Codable {
    /// Failed, or the answer was shown.
    case again
    /// Solved after a wrong move or a hint.
    case hard
    /// Solved first try.
    case good
}

/// The fixed review ladder (Chessable's MoveTrainer steps). FSRS replaces it once review logs exist.
public enum Ladder {
    static let hour = 3600.0, day = 86400.0
    public static let intervals: [TimeInterval] = [4 * hour, day, 3 * day, 7 * day, 14 * day, 30 * day, 90 * day, 180 * day]
    /// An item whose next gap is a month or more counts as kept.
    public static let keptLevel = 5
}

public struct ReviewItem: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let journey: String
    public let theme: String
    public internal(set) var level: Int
    public internal(set) var due: Date
}

/// The daily time limit, set as minutes and enforced as a count of items.
public struct DailyCap: Sendable, Hashable, Codable {
    public static let choices = [10, 15, 20]
    /// A planning figure until review logs give a real one.
    public static let secondsPerItem = 60
    public var minutes: Int

    public init(minutes: Int = 15) {
        self.minutes = minutes
    }

    public var items: Int { minutes * 60 / Self.secondsPerItem }
}

/// One spaced review queue shared by every running journey, under one daily cap.
/// Missed and hinted steps enter it; mastered steps leave a sample in it.
public struct ReviewQueue: Sendable, Hashable, Codable {
    public static let maxActiveJourneys = 3

    public private(set) var items: [String: ReviewItem] = [:]

    public init() {}

    /// Puts a position in review, first due after the ladder's first gap. A position already
    /// in review falls back to the first rung, as a miss would.
    public mutating func add(id: String, journey: String, theme: String, now: Date) {
        items[id] = ReviewItem(id: id, journey: journey, theme: theme, level: 0, due: now + Ladder.intervals[0])
    }

    /// Again drops to the first rung, Hard repeats the current gap, Good climbs one rung.
    /// The gap is counted from now, so coming back late never costs a rung.
    public mutating func grade(_ id: String, _ grade: Grade, now: Date) {
        guard var item = items[id] else { return }
        switch grade {
        case .again: item.level = 0
        case .hard: break
        case .good: item.level = min(item.level + 1, Ladder.intervals.count - 1)
        }
        item.due = now + Ladder.intervals[item.level]
        items[id] = item
    }

    /// Everything due, most overdue first.
    public func due(now: Date, journey: String? = nil) -> [ReviewItem] {
        items.values
            .filter { $0.due <= now && (journey == nil || $0.journey == journey) }
            .sorted { $0.due == $1.due ? $0.id < $1.id : $0.due < $1.due }
    }

    /// Today's reviews: the most overdue items that fit what is left of the cap, with journeys
    /// taking turns and confusable themes placed side by side.
    public func today(now: Date, cap: DailyCap, doneToday: Int) -> [ReviewItem] {
        let room = max(cap.items - doneToday, 0)
        return Self.interleaved(Array(due(now: now).prefix(room)))
    }

    /// Room left today for new steps, after reviews have taken their share.
    public func newRoom(now: Date, cap: DailyCap, doneToday: Int) -> Int {
        max(cap.items - doneToday - due(now: now).count, 0)
    }

    /// A journey may open a new step only while its own due backlog fits inside one day's cap.
    public func mayOpenNewStep(journey: String, now: Date, cap: DailyCap) -> Bool {
        due(now: now, journey: journey).count <= cap.items
    }

    /// The journeys that may take a new step now, in turn after `last`.
    public func newStepOrder(active: [String], after last: String?, now: Date, cap: DailyCap) -> [String] {
        let start = last.flatMap { active.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let turn = active.indices.map { active[(start + $0) % active.count] }
        return turn.filter { mayOpenNewStep(journey: $0, now: now, cap: cap) }
    }

    /// A journey is kept when every one of its review items has reached the month rung.
    public func isKept(journey: String) -> Bool {
        let mine = items.values.filter { $0.journey == journey }
        return !mine.isEmpty && mine.allSatisfy { $0.level >= Ladder.keptLevel }
    }

    static func interleaved(_ batch: [ReviewItem]) -> [ReviewItem] {
        var lanes: [String: [ReviewItem]] = [:]
        var laneOrder: [String] = []
        for item in batch {
            if lanes[item.journey] == nil { laneOrder.append(item.journey) }
            lanes[item.journey, default: []].append(item)
        }
        var turns: [ReviewItem] = []
        while turns.count < batch.count {
            for lane in laneOrder where !(lanes[lane]?.isEmpty ?? true) {
                turns.append(lanes[lane]!.removeFirst())
            }
        }
        var out: [ReviewItem] = []
        var left = turns
        while !left.isEmpty {
            let item = left.removeFirst()
            out.append(item)
            let partners = Confusable.partners(of: item.theme)
            if let i = left.firstIndex(where: { partners.contains($0.theme) }) {
                out.append(left.remove(at: i))
            }
        }
        return out
    }
}
